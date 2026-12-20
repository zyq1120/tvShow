import 'dart:math' as math;

String? formatVideoResolution(int? width, int? height) {
  if (width == null || height == null || width <= 0 || height <= 0) return null;
  final shortSide = math.min(width, height);
  final label = shortSide >= 2160
      ? '4K'
      : shortSide >= 1440
      ? '2K'
      : '${shortSide}p';
  return '$width×$height · $label';
}
