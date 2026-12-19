import '../widgets/dialog_confirmation.dart';

import 'package:flutter/material.dart';

import '../data/medicine_image.dart';

import '../widgets/dispensing_medicine_cards.dart';
import '../widgets/opening_adjustment.dart';

import '../models/demo_model.dart';
import '../theme/app_page.dart';

/// 执行状态的投影。只在 model.active 时使用；页面不拥有计时器或任务。
/// 点击暂停等按钮调用模型方法，监听通知后重新描述当前画面。
class DispensingPage extends StatelessWidget {
  const DispensingPage({super.key, required this.model});
  final DemoModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => SingleChildScrollView(
      padding: AppPage.insets(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DispensingIdentity(
            name: model.taskResidentName,
            bed: model.taskResidentBed,
            avatar: model.taskResidentAvatar,
          ),
          SizedBox(height: AppPage.isPhoneWidth(context) ? 16 : 38),
          DispensingMedicineCards(
            current: _displayMedicine(model.currentMedicine),
            next: model.nextMedicine == null
                ? null
                : _displayMedicine(model.nextMedicine!),
            count: model.count,
            stageLabel: model.stage == DispenseStage.running
                ? ''
                : model.stageLabel,
          ),

          const SizedBox(height: 24),
          _actions(context),
        ],
      ),
    ),
  );

  Widget _actions(BuildContext context) {
    // 执行页仅在 active 时挂载，保留暂停/继续、跳过和调整开口。
    final running = model.stage == DispenseStage.running;
    final label = running ? '暂停' : '继续摆药';
    final icon = running ? Icons.pause_rounded : Icons.play_arrow_rounded;
    final action = running ? model.pause : model.resume;
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DispensingPrimaryButton(
          label: label,
          icon: icon,
          onPressed: model.active ? action : null,
        ),
        OutlinedButton.icon(
          key: const ValueKey('skip-medicine'),
          onPressed: model.active ? () => _skip(context) : null,
          icon: const Icon(Icons.skip_next_rounded, size: 20),
          label: const Text('跳过'),
        ),
        OpeningAdjustment(
          key: ValueKey((model.taskMedicines, model.medicineIndex)),
          gate: model.opening,
          enabled: model.active,
          trySubmit: (value) {
            model.setOpening(value);
            return true;
          },
        ),
      ],
    );
  }

  Future<void> _skip(BuildContext context) async {
    if (!model.active) return;
    final task = model.taskMedicines;
    final index = model.medicineIndex;
    model.pause();
    var prepared = true;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: Text('跳过${model.currentMedicine.name}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  model.nextMedicine == null
                      ? '已开仓（模拟）。确定后结束本次摆药。'
                      : '已开仓（模拟）。确定后开始摆${model.nextMedicine!.name}。',
                ),
                CheckboxListTile(
                  key: const ValueKey('skip-mark-prepared'),
                  title: const Text('将此药标记为已摆好'),
                  value: prepared,
                  onChanged: (v) => update(() => prepared = v!),
                ),
              ],
            ),
            actions: [
              FilledButton(
                key: const ValueKey('skip-confirm'),
                onPressed: () => Navigator.pop(context, prepared),
                child: const Text('确定'),
              ).asDialogConfirmation(),
            ],
          ),
        ),
      ),
    );
    if (result != null &&
        identical(task, model.taskMedicines) &&
        index == model.medicineIndex &&
        model.active) {
      model.skipCurrent(markPrepared: result, startNext: true);
    }
  }
}

DispensingMedicine _displayMedicine(Medicine medicine) => DispensingMedicine(
  id: medicine.id,
  name: medicine.name,
  form: medicine.form,
  strength: medicine.strength,
  target: medicine.target,
  image: medicineImageProvider(medicine.imageAsset),
);

class MedicinePhoto extends StatelessWidget {
  const MedicinePhoto({super.key, required this.medicine});
  final Medicine medicine;
  @override
  Widget build(BuildContext context) => MedicineImage(
    name: medicine.name,
    image: medicineImageProvider(medicine.imageAsset),
  );
}
