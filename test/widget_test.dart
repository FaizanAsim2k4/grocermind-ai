import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/features/auth/widgets/auth_widgets.dart';

// The app itself now needs Firebase, which is not available in unit tests,
// so this file checks the form validation rules instead.
void main() {
  group('Validators', () {
    test('email', () {
      expect(Validators.email('user@example.com'), isNull);
      expect(Validators.email('not-an-email'), isNotNull);
      expect(Validators.email(''), isNotNull);
    });

    test('password', () {
      expect(Validators.password('short1'), isNotNull);
      expect(Validators.password('nonumbershere'), isNotNull);
      expect(Validators.password('grocery123'), isNull);
    });
  });
}
