import 'package:flutter/material.dart';

/// آیکون هر دسته آماده. برای دسته‌هایی که ادمین می‌سازد آیکون عمومی است.
IconData categoryIcon(String id) {
  switch (id) {
    case 'cat-battery':
      return Icons.battery_charging_full;
    case 'cat-lights':
      return Icons.lightbulb_outline;
    case 'cat-filters':
      return Icons.filter_alt_outlined;
    case 'cat-brakes':
      return Icons.album_outlined;
    case 'cat-ignition':
      return Icons.bolt;
    case 'cat-cables':
      return Icons.cable;
    case 'cat-fuses':
      return Icons.electrical_services;
    case 'cat-starter':
      return Icons.flash_on;
    case 'cat-sensors':
      return Icons.sensors;
    case 'cat-belts':
      return Icons.autorenew;
    case 'cat-fluids':
      return Icons.opacity;
    case 'cat-body':
      return Icons.directions_car_outlined;
    case 'cat-misc':
      return Icons.category_outlined;
    default:
      return Icons.label_outline;
  }
}