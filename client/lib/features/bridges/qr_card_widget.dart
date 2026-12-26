import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Split large ECH provisioning data at QR byte boundaries. Accept only full
/// reassembly before passing the signed invitation to BridgeShareService.
class InviteParts {
  final Map<int, String> _parts = {};
  int? _total;
  int get received => _parts.length;
  static List<String> split(String data) {
    if (data.length <= 800) return [data];
    final count = (data.length + 799) ~/ 800;
    return [
      for (var i = 0; i < count; i++)
        'noct:part:$count:$i:${data.substring(i * 800, math.min((i + 1) * 800, data.length))}',
    ];
  }

  String? accept(String code) {
    if (!code.startsWith('noct:part:')) return code;
    final fields = code.split(':');
    if (fields.length != 5) return null;
    final total = int.tryParse(fields[2]), index = int.tryParse(fields[3]);
    if (total == null ||
        total < 2 ||
        total > 14 ||
        index == null ||
        index < 0 ||
        index >= total ||
        fields[4].length > 800 ||
        (_total != null && _total != total))
      return null;
    _total = total;
    _parts[index] = fields[4];
    if (received != total) return null;
    return List.generate(total, (i) => _parts[i]!).join();
  }
}

class QrCardWidget extends StatefulWidget {
  final String data;
  final bool bridge, ech;
  const QrCardWidget.contact(this.data, {super.key})
    : bridge = false,
      ech = false;
  const QrCardWidget.bridge(this.data, {super.key, required this.ech})
    : bridge = true;
  @override
  State<QrCardWidget> createState() => _QrCardState();
}

class _QrCardState extends State<QrCardWidget> {
  int page = 0;
  late List<String> codes = InviteParts.split(widget.data);
  @override
  void didUpdateWidget(QrCardWidget old) {
    super.didUpdateWidget(old);
    if (old.data != widget.data) {
      page = 0;
      codes = InviteParts.split(widget.data);
    }
  }

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.bridge ? 394 : 292),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(26),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.bridge
                    ? (widget.ech ? 'Карманный мост  •  ECH' : 'Карманный мост')
                    : 'Контакт  •  PQXDH',
                style: const TextStyle(
                  color: Color(0xff191d38),
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              RepaintBoundary(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: QrImageView(
                    data: codes[page],
                    backgroundColor: Colors.white,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                    padding: const EdgeInsets.all(10),
                  ),
                ),
              ),
              if (codes.length > 1)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Предыдущий',
                      color: Colors.black,
                      onPressed: () =>
                          setState(() => page = (page - 1) % codes.length),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text(
                      '${page + 1} / ${codes.length}',
                      style: const TextStyle(color: Colors.black),
                    ),
                    IconButton(
                      tooltip: 'Следующий',
                      color: Colors.black,
                      onPressed: () =>
                          setState(() => page = (page + 1) % codes.length),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
