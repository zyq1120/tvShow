import 'package:material_ui/material_ui.dart';

class ChannelLogo extends StatelessWidget {
  const ChannelLogo({
    super.key,
    required this.urls,
    required this.placeholder,
    this.imageProvider,
  });
  final List<String> urls;
  final Widget placeholder;
  final ImageProvider Function(String url)? imageProvider;

  @override
  Widget build(BuildContext context) {
    Widget imageAt(int index) {
      if (index >= urls.length) return placeholder;
      final url = urls[index];
      return Image(
        key: ValueKey('channel-logo-$url'),
        image: imageProvider?.call(url) ?? NetworkImage(url),
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => imageAt(index + 1),
      );
    }

    return imageAt(0);
  }
}
