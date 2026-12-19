import 'package:pillxai_execution_core/execution_core.dart';
import 'package:test/test.dart';

void main() {
  test('a persisted issued matrix retains its count and pending command', () {
    final state = ExecutionState()
      ..matrixIssued = true
      ..count = 7
      ..pending = 'stop';
    final restored = ExecutionState.fromJson(state.toJson());
    expect(restored.matrixIssued, isTrue);
    expect(restored.count, 7);
    expect(restored.pending, 'stop');
    expect(restored.acknowledged, isFalse);
  });
}
