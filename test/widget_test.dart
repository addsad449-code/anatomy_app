import 'package:anatomy_app/atlas_data.dart';
import 'package:anatomy_app/main.dart';
import 'package:anatomy_app/model3d.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Приложение запускается', (tester) async {
    await tester.pumpWidget(const MyApp());
    expect(find.text('3D Атлас'), findsWidgets);
  });

  test('3D-модели читаются и совпадают со списком частей', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final key in atlas.keys) {
      final model = await Model.load('assets/models/$key.bin');
      expect(model.triangleCount, greaterThan(0));
      for (final node in model.nodes) {
        expect(node.part, lessThan(atlas[key]!.length));
      }
    }
  });
}
