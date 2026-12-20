import 'package:flutter/material.dart';

class RadioStation {
  const RadioStation({
    required this.id,
    required this.name,
    required this.frequency,
    required this.city,
    required this.category,
    required this.streamUrl,
    required this.logoUrl,
    required this.colorHex,
  });

  final String id;
  final String name;
  final String frequency;
  final String city;
  final String category;
  final String streamUrl;
  final String logoUrl;
  final String colorHex;

  Color get accentColor {
    final hex = colorHex.replaceAll('#', '').trim();
    final v = int.tryParse(hex, radix: 16);
    if (v == null) return const Color(0xFF00C2FF);
    return Color(hex.length == 6 ? (0xFF000000 | v) : v);
  }

  String get monogram {
    final parts = name
        .replaceAll(RegExp(r'\b(fm|radio|tz|tanzania)\b', caseSensitive: false), '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) {
      final clean = name.trim();
      return clean.length >= 2 ? clean.substring(0, 2).toUpperCase() : 'FM';
    }
    if (parts.length == 1) {
      final w = parts.first;
      return w.length >= 2 ? w.substring(0, 2).toUpperCase() : w.toUpperCase();
    }
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }

  factory RadioStation.fromJson(Map<String, dynamic> j) {
    return RadioStation(
      id: (j['id'] ?? '').toString().trim(),
      name: (j['name'] ?? '').toString().trim(),
      frequency: (j['frequency'] ?? 'FM Live').toString().trim(),
      city: (j['city'] ?? 'Tanzania').toString().trim(),
      category: (j['category'] ?? 'Burudani').toString().trim(),
      streamUrl: (j['streamUrl'] ?? j['stream_url'] ?? '').toString().trim(),
      logoUrl: (j['logoUrl'] ?? j['logo_url'] ?? '').toString().trim(),
      colorHex: (j['colorHex'] ?? j['color_hex'] ?? '#00C2FF').toString().trim(),
    );
  }
}
