// 3D-просмотрщик на чистом Flutter: работает на iOS и Windows без плагинов.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'atlas_data.dart';
import 'content.dart';

Color hexColor(String hex) =>
    Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));

// ================= ЗАГРУЗКА МОДЕЛИ =================

class MeshNode {
  final int part;
  final double mx, my, mz; // сдвиг при полной «разборке»
  final Float32List vertices;
  final Uint32List indices;
  MeshNode(this.part, this.mx, this.my, this.mz, this.vertices, this.indices);
}

class Model {
  final List<MeshNode> nodes;
  int vertexCount = 0, triangleCount = 0;
  // Половина ширины и высоты: в сборе (0) и разобранном виде (1).
  double width0 = 0, height0 = 0, width1 = 0, height1 = 0;

  Model(this.nodes) {
    for (final n in nodes) {
      final v = n.vertices;
      vertexCount += v.length ~/ 3;
      triangleCount += n.indices.length ~/ 3;
      for (var i = 0; i < v.length; i += 3) {
        final x = v[i], y = v[i + 1], z = v[i + 2];
        final ex = x + n.mx, ey = y + n.my, ez = z + n.mz;
        width0 = math.max(width0, math.sqrt(x * x + z * z));
        width1 = math.max(width1, math.sqrt(ex * ex + ez * ez));
        height0 = math.max(height0, y.abs());
        height1 = math.max(height1, ey.abs());
      }
    }
  }

  static Future<Model> load(String asset) async {
    final data = await rootBundle.load(asset);
    var offset = 0;
    int u32() {
      final value = data.getUint32(offset, Endian.little);
      offset += 4;
      return value;
    }

    double f32() {
      final value = data.getFloat32(offset, Endian.little);
      offset += 4;
      return value;
    }

    if (u32() != 0x314D4E41) throw const FormatException('Неизвестный формат');
    final count = u32();
    final nodes = <MeshNode>[];
    for (var k = 0; k < count; k++) {
      final part = u32();
      final mx = f32(), my = f32(), mz = f32();
      final vertexCount = u32();
      final triangleCount = u32();
      final vertices = Float32List(vertexCount * 3);
      for (var i = 0; i < vertices.length; i++) {
        vertices[i] = f32();
      }
      final indices = Uint32List(triangleCount * 3);
      for (var i = 0; i < indices.length; i++) {
        indices[i] = u32();
      }
      nodes.add(MeshNode(part, mx, my, mz, vertices, indices));
    }
    return Model(nodes);
  }
}

// ================= СЦЕНА: ПОВОРОТ, МАСШТАБ, ОТРИСОВКА =================

class Scene extends ChangeNotifier {
  static const _buckets = 4096;

  final Model model;
  final List<int> colors; // 0xRRGGBB для каждой части
  final selected = ValueNotifier<int?>(null);

  double yaw = 0, pitch = 0.1, zoom = 1, explode = 0;
  Offset pan = Offset.zero;

  // Буферы выделяются один раз, чтобы не нагружать память при вращении.
  final Float32List _view, _screen, _depth, _light;
  final Float32List positions;
  final Int32List vertexColors;
  final Int32List _triangles, _part, _bucket, _order;
  final Int32List _counts = Int32List(_buckets);

  Scene(this.model, this.colors)
      : _view = Float32List(model.vertexCount * 3),
        _screen = Float32List(model.vertexCount * 2),
        _depth = Float32List(model.triangleCount),
        _light = Float32List(model.triangleCount),
        positions = Float32List(model.triangleCount * 6),
        vertexColors = Int32List(model.triangleCount * 3),
        _triangles = Int32List(model.triangleCount * 3),
        _part = Int32List(model.triangleCount),
        _bucket = Int32List(model.triangleCount),
        _order = Int32List(model.triangleCount) {
    var base = 0, t = 0;
    for (final n in model.nodes) {
      for (var i = 0; i < n.indices.length; i += 3, t++) {
        _triangles[t * 3] = base + n.indices[i];
        _triangles[t * 3 + 1] = base + n.indices[i + 1];
        _triangles[t * 3 + 2] = base + n.indices[i + 2];
        _part[t] = n.part;
      }
      base += n.vertices.length ~/ 3;
    }
  }

  void rotate(Offset delta) {
    yaw += delta.dx * 0.01;
    pitch = (pitch + delta.dy * 0.01).clamp(-1.55, 1.55).toDouble();
    notifyListeners();
  }

  void move(Offset delta) {
    pan += delta;
    notifyListeners();
  }

  void scaleBy(double factor) {
    zoom = (zoom * factor).clamp(0.4, 10.0).toDouble();
    notifyListeners();
  }

  void setExplode(double value) {
    explode = value;
    notifyListeners();
  }

  void reset() {
    yaw = 0;
    pitch = 0.1;
    zoom = 1;
    explode = 0;
    pan = Offset.zero;
    selected.value = null;
    notifyListeners();
  }

  void render(Size size) {
    final cosY = math.cos(yaw), sinY = math.sin(yaw);
    final cosP = math.cos(pitch), sinP = math.sin(pitch);
    final halfW = ui.lerpDouble(model.width0, model.width1, explode)!;
    final halfH = ui.lerpDouble(model.height0, model.height1, explode)!;
    final scale =
        math.min(size.width / (2 * halfW), size.height / (2 * halfH)) *
            0.9 *
            zoom;
    final cx = size.width / 2 + pan.dx, cy = size.height / 2 + pan.dy;

    // 1. Поворачиваем и проецируем вершины.
    var v = 0;
    for (final n in model.nodes) {
      final data = n.vertices;
      final ox = n.mx * explode, oy = n.my * explode, oz = n.mz * explode;
      for (var i = 0; i < data.length; i += 3, v++) {
        final x = data[i] + ox, y = data[i + 1] + oy, z = data[i + 2] + oz;
        final rx = x * cosY + z * sinY;
        final rz = z * cosY - x * sinY;
        final ry = y * cosP - rz * sinP;
        _view[v * 3] = rx;
        _view[v * 3 + 1] = ry;
        _view[v * 3 + 2] = y * sinP + rz * cosP;
        _screen[v * 2] = cx + rx * scale;
        _screen[v * 2 + 1] = cy - ry * scale;
      }
    }

    // 2. Глубина и освещённость каждого треугольника.
    var near = -double.infinity, far = double.infinity;
    for (var t = 0; t < model.triangleCount; t++) {
      final a = _triangles[t * 3] * 3;
      final b = _triangles[t * 3 + 1] * 3;
      final c = _triangles[t * 3 + 2] * 3;
      final ux = _view[b] - _view[a];
      final uy = _view[b + 1] - _view[a + 1];
      final uz = _view[b + 2] - _view[a + 2];
      final wx = _view[c] - _view[a];
      final wy = _view[c + 1] - _view[a + 1];
      final wz = _view[c + 2] - _view[a + 2];
      var nx = uy * wz - uz * wy;
      var ny = uz * wx - ux * wz;
      var nz = ux * wy - uy * wx;
      if (nz < 0) {
        nx = -nx;
        ny = -ny;
        nz = -nz;
      }
      final length = math.sqrt(nx * nx + ny * ny + nz * nz);
      final dot =
          length == 0 ? 0.0 : (-0.35 * nx + 0.45 * ny + 0.82 * nz) / length;
      _light[t] = 0.35 + 0.65 * math.max(0.0, dot);
      final depth = _view[a + 2] + _view[b + 2] + _view[c + 2];
      _depth[t] = depth;
      near = math.max(near, depth);
      far = math.min(far, depth);
    }

    // 3. Сортировка: сначала дальние треугольники, потом ближние.
    final range = near - far;
    final step = range > 0 ? (_buckets - 1) / range : 0.0;
    _counts.fillRange(0, _buckets, 0);
    for (var t = 0; t < model.triangleCount; t++) {
      final k = ((_depth[t] - far) * step).toInt().clamp(0, _buckets - 1);
      _bucket[t] = k;
      _counts[k]++;
    }
    var sum = 0;
    for (var k = 0; k < _buckets; k++) {
      final count = _counts[k];
      _counts[k] = sum;
      sum += count;
    }
    for (var t = 0; t < model.triangleCount; t++) {
      _order[_counts[_bucket[t]]++] = t;
    }

    // 4. Заполняем буферы для видеокарты.
    final chosen = selected.value;
    for (var i = 0; i < model.triangleCount; i++) {
      final t = _order[i];
      final part = _part[t];
      final color = colors[part];
      final light = _light[t];
      final alpha = chosen == null || chosen == part ? 255 : 30;
      final r = (((color >> 16) & 255) * light).toInt();
      final g = (((color >> 8) & 255) * light).toInt();
      final b = ((color & 255) * light).toInt();
      final argb = (alpha << 24) | (r << 16) | (g << 8) | b;
      for (var j = 0; j < 3; j++) {
        final vertex = _triangles[t * 3 + j];
        positions[i * 6 + j * 2] = _screen[vertex * 2];
        positions[i * 6 + j * 2 + 1] = _screen[vertex * 2 + 1];
        vertexColors[i * 3 + j] = argb;
      }
    }
  }

  /// Часть модели под точкой нажатия (самая ближняя к зрителю).
  int? pick(Offset p) {
    for (var i = model.triangleCount - 1; i >= 0; i--) {
      final o = i * 6;
      final ax = positions[o], ay = positions[o + 1];
      final bx = positions[o + 2], by = positions[o + 3];
      final cx = positions[o + 4], cy = positions[o + 5];
      final d1 = (p.dx - bx) * (ay - by) - (ax - bx) * (p.dy - by);
      final d2 = (p.dx - cx) * (by - cy) - (bx - cx) * (p.dy - cy);
      final d3 = (p.dx - ax) * (cy - ay) - (cx - ax) * (p.dy - ay);
      final negative = d1 < 0 || d2 < 0 || d3 < 0;
      final positive = d1 > 0 || d2 > 0 || d3 > 0;
      if (!(negative && positive) && (d1 != 0 || d2 != 0 || d3 != 0)) {
        return _part[_order[i]];
      }
    }
    return null;
  }

  @override
  void dispose() {
    selected.dispose();
    super.dispose();
  }
}

class ScenePainter extends CustomPainter {
  final Scene scene;
  ScenePainter(this.scene)
      : super(repaint: Listenable.merge([scene, scene.selected]));

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    scene.render(size);
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      scene.positions,
      colors: scene.vertexColors,
    );
    canvas.clipRect(Offset.zero & size);
    canvas.drawVertices(
        vertices, BlendMode.dst, Paint()..color = const Color(0xFFFFFFFF));
    vertices.dispose();
  }

  @override
  bool shouldRepaint(ScenePainter old) => old.scene != scene;
}

// ================= ЭКРАН 3D-МОДЕЛИ =================

class ModelScreen extends StatefulWidget {
  final Topic topic;
  const ModelScreen({super.key, required this.topic});

  @override
  State<ModelScreen> createState() => _ModelScreenState();
}

class _ModelScreenState extends State<ModelScreen> {
  late final List<Part> _parts = widget.topic.parts.values.toList();
  Scene? _scene;
  Object? _error;
  double _lastScale = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final model =
          await Model.load('assets/models/${widget.topic.atlasKey}.bin');
      if (!mounted) return;
      setState(() {
        _scene = Scene(model, [
          for (final p in _parts) int.parse(p.color.substring(1), radix: 16),
        ]);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _scene?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scene = _scene;
    return Scaffold(
      appBar: AppBar(title: Text(widget.topic.title)),
      body: _error != null
          ? Center(child: Text('Не удалось загрузить модель: $_error'))
          : scene == null
              ? const Center(child: CircularProgressIndicator())
              : SafeArea(
                  child: LayoutBuilder(builder: (context, box) {
                    final wide = box.maxWidth >= 850;
                    return Row(
                      children: [
                        if (wide)
                          SizedBox(
                              width: 290,
                              child: PartList(parts: _parts, scene: scene)),
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(child: _viewer(scene, wide)),
                              _toolbar(scene, wide),
                            ],
                          ),
                        ),
                      ],
                    );
                  }),
                ),
    );
  }

  Widget _viewer(Scene scene, bool wide) {
    return LayoutBuilder(builder: (context, box) {
      return Stack(
        children: [
          Positioned.fill(
            child: Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) {
                  scene.scaleBy(math.exp(-event.scrollDelta.dy * 0.0015));
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) =>
                    scene.selected.value = scene.pick(d.localPosition),
                onScaleStart: (_) => _lastScale = 1,
                onScaleUpdate: (d) {
                  scene.scaleBy(d.scale / _lastScale);
                  _lastScale = d.scale;
                  if (d.pointerCount >= 2) {
                    scene.move(d.focalPointDelta);
                  } else {
                    scene.rotate(d.focalPointDelta);
                  }
                },
                child: CustomPaint(
                    size: Size.infinite, painter: ScenePainter(scene)),
              ),
            ),
          ),
          Positioned(
            left: wide ? null : 8,
            right: 8,
            bottom: 8,
            width: wide ? 360 : null,
            child: ValueListenableBuilder<int?>(
              valueListenable: scene.selected,
              builder: (context, index, _) {
                if (index == null) return const SizedBox.shrink();
                return Card(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * 0.45),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(_parts[index].name,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge),
                              ),
                              IconButton(
                                tooltip: 'Закрыть',
                                onPressed: () => scene.selected.value = null,
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                          Text(_parts[index].notes,
                              style: const TextStyle(fontSize: 16, height: 1.4)),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      );
    });
  }

  Widget _toolbar(Scene scene, bool wide) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          if (wide) const Text('Разобрать'),
          Expanded(
            child: ListenableBuilder(
              listenable: scene,
              builder: (context, _) => Slider(
                value: scene.explode,
                label: 'Разобрать',
                onChanged: scene.setExplode,
              ),
            ),
          ),
          IconButton(
              tooltip: 'Отдалить',
              onPressed: () => scene.scaleBy(0.8),
              icon: const Icon(Icons.zoom_out)),
          IconButton(
              tooltip: 'Приблизить',
              onPressed: () => scene.scaleBy(1.25),
              icon: const Icon(Icons.zoom_in)),
          IconButton(
              tooltip: 'Сбросить',
              onPressed: scene.reset,
              icon: const Icon(Icons.restart_alt)),
          if (!wide)
            IconButton(
              tooltip: 'Все части',
              icon: const Icon(Icons.list),
              onPressed: () => showModalBottomSheet(
                context: context,
                showDragHandle: true,
                builder: (sheet) => PartList(
                  parts: _parts,
                  scene: scene,
                  onPicked: () => Navigator.pop(sheet),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class PartList extends StatefulWidget {
  final List<Part> parts;
  final Scene scene;
  final VoidCallback? onPicked;
  const PartList(
      {super.key, required this.parts, required this.scene, this.onPicked});

  @override
  State<PartList> createState() => _PartListState();
}

class _PartListState extends State<PartList> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final found = [
      for (var i = 0; i < widget.parts.length; i++)
        if (widget.parts[i].name.toLowerCase().contains(query)) i,
    ];
    return Material(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Найти часть',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          Expanded(
            child: ValueListenableBuilder<int?>(
              valueListenable: widget.scene.selected,
              builder: (context, selected, _) => ListView(
                children: [
                  for (final i in found)
                    ListTile(
                      dense: true,
                      selected: selected == i,
                      leading: CircleAvatar(
                          radius: 7,
                          backgroundColor: hexColor(widget.parts[i].color)),
                      title: Text(widget.parts[i].name),
                      onTap: () {
                        widget.scene.selected.value = i;
                        widget.onPicked?.call();
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
