import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

class RamPhoto extends StatefulWidget {
  final Uint8List bytes;
  const RamPhoto(this.bytes, {super.key});
  @override
  State<RamPhoto> createState() => _PhotoState();
}

class _PhotoState extends State<RamPhoto> {
  late final image = MemoryImage(widget.bytes);
  @override
  void dispose() {
    image.evict().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
    ),
    body: Center(
      child: InteractiveViewer(
        minScale: .5,
        maxScale: 6,
        child: Image(image: image),
      ),
    ),
  );
}
