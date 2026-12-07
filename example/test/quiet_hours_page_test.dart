import 'package:fitbit_air_example/demo/quiet_hours_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a daytime window covers its start but not its end', () {
    expect(inQuietWindow(9 * 60, 9 * 60, 17 * 60), isTrue);
    expect(inQuietWindow(17 * 60, 9 * 60, 17 * 60), isFalse);
    expect(inQuietWindow(8 * 60, 9 * 60, 17 * 60), isFalse);
  });

  test('a window past midnight wraps like the relay check', () {
    expect(inQuietWindow(23 * 60, 22 * 60, 7 * 60), isTrue);
    expect(inQuietWindow(3 * 60, 22 * 60, 7 * 60), isTrue);
    expect(inQuietWindow(7 * 60, 22 * 60, 7 * 60), isFalse);
    expect(inQuietWindow(12 * 60, 22 * 60, 7 * 60), isFalse);
  });
}
