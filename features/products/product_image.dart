import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../data/providers.dart';

/// نمایش عکس کالا. اگر عکسی نباشد یا فایل هنوز نرسیده باشد، آیکون خالی نشان می‌دهد.
class ProductImage extends ConsumerWidget {
  const ProductImage({
    super.key,
    required this.imageName,
    this.size = 56,
    this.borderRadius = 8,
  });

  final String? imageName;
  final double size;
  final double borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dir = ref.watch(imagesDirProvider).value;

    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Icon(Icons.image_outlined, size: size * 0.45),
    );

    if (imageName == null || dir == null) return placeholder;

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Image.file(
        File(p.join(dir, imageName!)),
        width: size,
        height: size,
        fit: BoxFit.cover,
        // کوچک‌تر کردن در حافظه، برای صرفه‌جویی در رم گوشی
        cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
        errorBuilder: (_, __, ___) => placeholder,
      ),
    );
  }
}