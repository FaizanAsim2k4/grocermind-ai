import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/features/voice/voice_parser.dart';
import 'package:grocermind_ai/models/grocery_item.dart';

void main() {
  group('TC-10: valid voice commands', () {
    test('Add 2 kg of sugar', () {
      final r = VoiceCommandParser.parse('Add 2 kg of sugar');
      expect(r.commands.length, 1);
      final c = r.commands.first;
      expect(c.action, VoiceAction.add);
      expect(c.name, 'Sugar');
      expect(c.quantity, 2);
      expect(c.unit, 'kg');
      expect(c.category, ItemCategory.pantry);
    });

    test('multi-item command', () {
      final r = VoiceCommandParser.parse(
          'add 2 kg sugar and 1 litre milk and 12 eggs');
      expect(r.commands.length, 3);
      expect(r.commands[0].name, 'Sugar');
      expect(r.commands[1].name, 'Milk');
      expect(r.commands[1].unit, 'L');
      expect(r.commands[2].name, 'Eggs');
      expect(r.commands[2].quantity, 12);
      expect(r.commands[2].action, VoiceAction.add);
    });

    test('number words', () {
      final c = VoiceCommandParser.parse('add two litres of milk').commands.first;
      expect(c.quantity, 2);
      expect(c.unit, 'L');
    });

    test('attached unit: 2kg', () {
      final c = VoiceCommandParser.parse('add 2kg sugar').commands.first;
      expect(c.quantity, 2);
      expect(c.unit, 'kg');
    });

    test('filler words and "a dozen"', () {
      final c = VoiceCommandParser.parse('please add a dozen eggs').commands.first;
      expect(c.quantity, 1);
      expect(c.unit, 'dozen');
      expect(c.name, 'Eggs');
    });

    test('verb is shared across items', () {
      final r = VoiceCommandParser.parse('I bought 2 kg of rice and 3 apples');
      expect(r.commands.length, 2);
      expect(r.commands.every((c) => c.action == VoiceAction.add), true);
      expect(r.commands[1].name, 'Apples');
      expect(r.commands[1].category, ItemCategory.produce);
    });

    test('remove', () {
      final c = VoiceCommandParser.parse('remove milk').commands.first;
      expect(c.action, VoiceAction.remove);
      expect(c.name, 'Milk');
      expect(c.quantity, null);
    });

    test('ran out of', () {
      final c = VoiceCommandParser.parse('I ran out of milk').commands.first;
      expect(c.action, VoiceAction.remove);
      expect(c.name, 'Milk');
    });

    test('update', () {
      final c = VoiceCommandParser.parse('update rice to 3 kg').commands.first;
      expect(c.action, VoiceAction.update);
      expect(c.name, 'Rice');
      expect(c.quantity, 3);
      expect(c.unit, 'kg');
    });

    test('target phrase is ignored', () {
      final c = VoiceCommandParser.parse('add 2 liters of milk to the inventory')
          .commands
          .first;
      expect(c.name, 'Milk');
    });
  });

  group('TC-11: unclear or unrelated speech', () {
    test('unrelated sentence', () {
      expect(VoiceCommandParser.parse('the weather is nice today').isEmpty, true);
    });

    test('noise', () {
      expect(VoiceCommandParser.parse('hmm uh').isEmpty, true);
    });

    test('empty text', () {
      expect(VoiceCommandParser.parse('').isEmpty, true);
    });

    test('update without a quantity is rejected', () {
      expect(VoiceCommandParser.parse('update rice').isEmpty, true);
    });
  });
}
