import 'dart:io';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// گرفتن، کوچک کردن و ذخیره عکس کالاها.
/// عکس‌ها در پوشه product_images ذخیره می‌شوند و در دیتابیس فقط نام فایل
/// (مثل 3f2a....webp) می‌ماند. نام هر عکس یکتا است، پس همگام‌سازی ساده می‌شود.
class ImageService {
  final ImagePicker _picker = ImagePicker();

  Future<Directory> _dir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'product_images'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// مسیر پوشه عکس‌ها
  Future<String> directoryPath() async => (await _dir()).path;

  /// عکس را از دوربین یا گالری می‌گیرد، کوچک و WebP می‌کند، ذخیره می‌کند
  /// و نام فایل را برمی‌گرداند. اگر کاربر انصراف دهد null برمی‌گرداند.
  Future<String?> pickAndSave(ImageSource source) async {
    // سقف ۸۰۰ پیکسل برای بلندترین ضلع، با حفظ نسبت تصویر
    final picked = await _picker.pickImage(
      source: source,
      maxWidth: 800,
      maxHeight: 800,
      imageQuality: 90,
    );
    if (picked == null) return null;

    final name = '${const Uuid().v4()}.webp';
    final target = p.join((await _dir()).path, name);

    final result = await FlutterImageCompress.compressAndGetFile(
      picked.path,
      target,
      quality: 70,
      format: CompressFormat.webp,
      minWidth: 800,
      minHeight: 800,
    );

    // فایل موقت دوربین یا گالری دیگر لازم نیست
    try {
      await File(picked.path).delete();
    } catch (_) {}

    if (result == null) return null;
    return name;
  }

  /// پاک کردن فایل عکس (اگر وجود نداشته باشد خطا نمی‌دهد)
  Future<void> delete(String name) async {
    try {
      final file = File(p.join((await _dir()).path, name));
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}