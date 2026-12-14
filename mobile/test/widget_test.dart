import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hsm_cue_ai/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('shows the HSM CUE AI home screen', (tester) async {
    await tester.pumpWidget(const HsmCueApp());
    await tester.pumpAndSettle();

    expect(find.text('HSM CUE AI'), findsOneWidget);
    expect(find.text('المساعد'), findsOneWidget);
    expect(find.text('المهام'), findsOneWidget);
  });
}
