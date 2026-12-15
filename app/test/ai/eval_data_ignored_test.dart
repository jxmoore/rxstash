// Real medical receipts live in app/eval_data/ and must never be committed
// (the repository is public). This fails if git would track anything there.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

bool get _hasGit {
  try {
    return Process.runSync('git', ['rev-parse', '--git-dir']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  final skip = _hasGit ? false : 'git is not available';

  for (final path in [
    'eval_data/receipts/example.jpg',
    'eval_data/receipts/example.ocr.json',
    'eval_data/receipts/example.expected.json',
    'eval_data/results/2026-01-01.json',
    'eval_data/anything_else.txt',
  ]) {
    test('git ignores $path', () {
      final r = Process.runSync('git', [
        'check-ignore',
        '-q',
        '--no-index',
        path,
      ]);
      expect(r.exitCode, 0, reason: '$path must be gitignored');
    }, skip: skip);
  }

  test('nothing under eval_data is tracked', () {
    final r = Process.runSync('git', ['ls-files', '--', 'eval_data']);
    expect(r.exitCode, 0);
    expect((r.stdout as String).trim(), isEmpty);
  }, skip: skip);
}
