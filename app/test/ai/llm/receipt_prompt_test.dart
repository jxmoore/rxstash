import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:llamadart/llamadart.dart';
import 'package:rxstash/ai/llm/receipt_prompt.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/ocr_json.dart';
import 'package:rxstash/ai/suggestions.dart';

import '../ocr_helpers.dart';

final DateTime _now = DateTime(2026, 12, 15);

OcrResult _fixture(String name) =>
    decodeOcrResult(File('test/ai/fixtures/$name.ocr.json').readAsStringSync());

ReceiptSuggestions _parse(Map<String, Object?> reply, OcrResult ocr) =>
    parseReceiptReply(jsonEncode(reply), ocr, modelId: 'm', now: _now);

void main() {
  group('receiptPromptText', () {
    test('joins OCR lines on the same row', () {
      final text = receiptPromptText(_fixture('cvs_rx_label'));
      expect(text, contains(r'Your Copay  $12.50'));
      expect(text, contains('RX# 6012345  Date Filled: 11/03/2026'));
      expect(text.split('\n').first, 'CVS pharmacy');
    });

    test('collapses whitespace and drops empty lines', () {
      final text = receiptPromptText(ocrOf(['  A   B  ', '   ', 'C']));
      expect(text, 'A B\nC');
    });

    test('keeps short receipts whole', () {
      final ocr = _fixture('eob');
      final text = receiptPromptText(ocr);
      expect(text.split('\n'), hasLength(ocr.lines.length - 2));
      expect(text, isNot(contains('...')));
    });

    test('truncates long receipts: top, totals and bottom stay', () {
      final lines = [
        'GOOD CLINIC',
        'Date of Service: 03/04/2026',
        for (var i = 0; i < 200; i++) 'Item line number $i  \$1.00',
        r'Patient Balance Due  $42.00',
        for (var i = 0; i < 40; i++) 'Fine print paragraph $i',
        'Thank you',
      ];
      final text = receiptPromptText(ocrOf(lines), charBudget: 900);

      expect(text.length, lessThan(1000));
      expect(text, startsWith('GOOD CLINIC\nDate of Service: 03/04/2026'));
      expect(text, contains(r'Patient Balance Due $42.00'));
      expect(text, endsWith('Thank you'));
      expect(text, contains('...'));
      expect(text, isNot(contains(r'Item line number 100 $')));
    });

    test('cuts very long rows', () {
      final text = receiptPromptText(ocrOf(['x' * 500]));
      expect(text.length, 120);
    });

    test('user prompt delimits the text', () {
      final prompt = receiptUserPrompt(ocrOf(['Walgreens', 'TOTAL 5.00']));
      expect(prompt, contains('"""\nWalgreens\nTOTAL 5.00\n"""'));
    });
  });

  group('schema', () {
    test('has every field, all required and nullable', () {
      final props = receiptJsonSchema['properties']! as Map<String, Object?>;
      expect(props.keys, [
        'serviceDate',
        'provider',
        'description',
        'amount',
        'category',
      ]);
      expect(receiptJsonSchema['required'], props.keys.toList());
      expect(receiptJsonSchema['additionalProperties'], isFalse);
      final category = props['category']! as Map<String, Object?>;
      expect(category['enum'], [...defaultCategoryIds, null]);
    });

    test('llamadart accepts it as a structured-output schema', () {
      final output = LlamaStructuredOutput<Map<String, dynamic>>.jsonSchema(
        schema: Map<String, dynamic>.of(receiptJsonSchema),
        decoder: (j) => j,
      );
      expect(output.responseFormat['type'], 'json_schema');
      // And its validator agrees with what the parser expects.
      final ok = output.parse(
        '{"serviceDate":"2026-11-03","provider":"CVS","description":"Rx",'
        '"amount":12.5,"category":"pharmacy"}',
      );
      expect(ok['amount'], 12.5);
      expect(
        () => output.parse(
          '{"serviceDate":null,"provider":null,"description":null,'
          '"amount":null,"category":"food"}',
        ),
        throwsA(isA<LlamaException>()),
      );
    });

    test('system prompt is short', () {
      // Every token is prompt-processing time on a phone.
      expect(receiptSystemPrompt.length, lessThan(1100));
    });
  });

  group('parseReceiptReply', () {
    final cvs = _fixture('cvs_rx_label');

    test('reads a grounded reply with high confidence', () {
      final s = _parse({
        'serviceDate': '2026-11-03',
        'provider': 'CVS Pharmacy',
        'description': 'Atorvastatin 20mg tablets',
        'amount': 12.5,
        'category': 'pharmacy',
      }, cvs);

      expect(s.llmModelId, 'm');
      expect(s.serviceDate!.value, DateTime(2026, 11, 3));
      expect(s.serviceDate!.confidence, groundedConfidence);
      expect(s.serviceDate!.evidence!.text, contains('Date Filled'));
      expect(s.amountCents!.value, 1250);
      expect(s.amountCents!.confidence, groundedConfidence);
      expect(s.amountCents!.evidence!.text, r'$12.50');
      expect(s.provider!.value, 'CVS Pharmacy');
      expect(s.provider!.confidence, 0.75);
      expect(s.description!.confidence, 0.7);
      expect(s.categoryId!.value, 'pharmacy');
      expect(s.categoryId!.confidence, defaultLlmConfidence);
      for (final f in [
        s.serviceDate,
        s.provider,
        s.description,
        s.amountCents,
        s.categoryId,
      ]) {
        expect(f!.source, SuggestionSource.llm);
      }
    });

    test('nulls give no suggestion', () {
      final s = _parse({
        'serviceDate': null,
        'provider': null,
        'description': null,
        'amount': null,
        'category': null,
      }, cvs);
      expect(s.isEmpty, isTrue);
      expect(s.llmModelId, 'm');
    });

    test('values not in the text get a low confidence', () {
      final s = _parse({
        'serviceDate': '2026-10-01',
        'provider': 'Mayo Clinic',
        'description': 'Knee surgery consult',
        'amount': 99.99,
        'category': 'medical',
      }, cvs);
      expect(s.serviceDate!.confidence, ungroundedConfidence);
      expect(s.serviceDate!.evidence, isNull);
      expect(s.amountCents!.value, 9999);
      expect(s.amountCents!.confidence, ungroundedConfidence);
      expect(s.provider!.confidence, 0.35);
      expect(s.description!.confidence, 0.45);
    });

    test('finds amounts and dates written differently in the text', () {
      final noisy = _fixture('noisy_receipt');
      final s = _parse({
        'serviceDate': '2026-12-01', // "12-01-26"
        'provider': 'QuickCare Urgent Care', // "~ QUICKCARE URGENT CARE ~"
        'amount': 125, // "S125.00"
      }, noisy);
      expect(s.serviceDate!.confidence, groundedConfidence);
      expect(s.amountCents!.value, 12500);
      expect(s.amountCents!.confidence, groundedConfidence);
      expect(s.provider!.confidence, 0.75);
    });

    test('rejects impossible and future dates', () {
      for (final bad in [
        '2026-02-30',
        '2026-13-01',
        '2026-00-10',
        '1999-12-31',
        '2027-01-01',
        '11/03/2026',
        'yesterday',
      ]) {
        expect(
          _parse({'serviceDate': bad}, cvs).serviceDate,
          isNull,
          reason: bad,
        );
      }
      expect(
        _parse({'serviceDate': '2024-02-29'}, cvs).serviceDate!.value,
        DateTime(2024, 2, 29),
      );
    });

    test('rejects negative, zero, huge and non-numeric amounts', () {
      for (final bad in <Object?>[-12.5, 0, 100000.01, '12.50', true]) {
        expect(
          _parse({'amount': bad}, cvs).amountCents,
          isNull,
          reason: '$bad',
        );
      }
      expect(_parse({'amount': 100000}, cvs).amountCents!.value, 10000000);
    });

    test('rounds amounts to cents without float drift', () {
      expect(_parse({'amount': 0.29}, cvs).amountCents!.value, 29);
      expect(_parse({'amount': 1234.565}, cvs).amountCents!.value, 123457);
      expect(_parse({'amount': 27.47}, cvs).amountCents!.value, 2747);
    });

    test('rejects unknown categories, normalizes case', () {
      expect(_parse({'category': 'food'}, cvs).categoryId, isNull);
      expect(_parse({'category': 7}, cvs).categoryId, isNull);
      expect(_parse({'category': 'Dental'}, cvs).categoryId!.value, 'dental');
    });

    test('drops placeholder text and caps length', () {
      expect(_parse({'provider': 'Unknown'}, cvs).provider, isNull);
      expect(_parse({'provider': '  N/A '}, cvs).provider, isNull);
      expect(_parse({'description': ''}, cvs).description, isNull);
      final long = _parse({'description': 'word ' * 40}, cvs).description!;
      expect(long.value.length, lessThanOrEqualTo(maxDescriptionLength));
      expect(
        _parse({'provider': '  CVS   pharmacy '}, cvs).provider!.value,
        'CVS pharmacy',
      );
    });

    test('tolerates a code fence around the object', () {
      final s = parseReceiptReply(
        '```json\n{"amount": 12.50}\n```',
        cvs,
        modelId: 'm',
        now: _now,
      );
      expect(s.amountCents!.value, 1250);
    });

    test('throws on a reply that is not a JSON object', () {
      for (final bad in ['', 'sorry', '[1, 2]', '{"amount": }']) {
        expect(
          () => parseReceiptReply(bad, cvs, modelId: 'm', now: _now),
          throwsFormatException,
          reason: bad,
        );
      }
    });
  });
}
