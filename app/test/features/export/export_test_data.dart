import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:rxstash/domain/receipt.dart';

/// A tiny valid JPEG, [width] x [height], filled with one color.
Uint8List tinyJpeg({int width = 8, int height = 6, int shade = 120}) {
  final image = img.Image(width: width, height: height)
    ..clear(img.ColorRgb8(shade, 80, 200));
  return img.encodeJpg(image);
}

/// Minimal bytes that start like a PDF.
final Uint8List fakePdf = Uint8List.fromList('%PDF-1.4\n%%EOF\n'.codeUnits);

/// Writes [bytes] where an ImageStore rooted at [base] keeps [file] of
/// receipt [receiptId].
void writeStored(
  Directory base,
  String receiptId,
  String file,
  List<int> bytes,
) {
  final f = File(p.join(base.path, receiptId, file));
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes);
}

const Attachment jpg1 = Attachment(file: 'img_1.jpg', mime: 'image/jpeg');
const Attachment jpg2 = Attachment(file: 'img_2.jpg', mime: 'image/jpeg');
const Attachment pdf1 = Attachment(file: 'doc_1.pdf', mime: 'application/pdf');
