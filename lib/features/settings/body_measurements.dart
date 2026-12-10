import 'dart:convert';

import 'package:flutter/material.dart';

import 'appearance/app_appearance.dart';

/// 칼로리 추정에 쓰는 키와 체중을 휴대전화에만 보관합니다.
class BodyMeasurements extends ChangeNotifier {
  BodyMeasurements({AppearanceStore? store}) : _providedStore = store;

  static final instance = BodyMeasurements();
  static const _key = 'body.measurements';
  static const _legacyWeightKey = 'body.weight_kg';

  final AppearanceStore? _providedStore;
  late final AppearanceStore _store = _providedStore ?? DeviceAppearanceStore();
  double? _heightCm;
  double? _weightKg;

  double? get heightCm => _heightCm;
  double? get weightKg => _weightKg;

  static bool validHeight(double value) =>
      value.isFinite && value >= 100 && value <= 250;

  static bool validWeight(double value) =>
      value.isFinite && value >= 30 && value <= 200;

  Future<void> load() async {
    try {
      final saved = await _store.read(_key);
      if (saved == null) {
        final weight = double.tryParse(
          await _store.read(_legacyWeightKey) ?? '',
        );
        _heightCm = null;
        _weightKg = weight != null && validWeight(weight) ? weight : null;
      } else {
        final data = jsonDecode(saved);
        if (data is Map<String, dynamic>) {
          final height = data['height_cm'];
          final weight = data['weight_kg'];
          _heightCm = height is num && validHeight(height.toDouble())
              ? height.toDouble()
              : null;
          _weightKg = weight is num && validWeight(weight.toDouble())
              ? weight.toDouble()
              : null;
        }
      }
      notifyListeners();
    } catch (_) {
      // 선택 설정을 불러오지 못해도 앱은 시작할 수 있어야 합니다.
    }
  }

  Future<void> save({
    required double? heightCm,
    required double? weightKg,
  }) async {
    if (heightCm != null && !validHeight(heightCm)) {
      throw ArgumentError.value(heightCm, 'heightCm');
    }
    if (weightKg != null && !validWeight(weightKg)) {
      throw ArgumentError.value(weightKg, 'weightKg');
    }
    if (_heightCm == heightCm && _weightKg == weightKg) return;
    // 한 번에 저장해 두 값 중 하나만 바뀌는 일을 막습니다.
    await _store.write(
      _key,
      jsonEncode({'height_cm': heightCm, 'weight_kg': weightKg}),
    );
    _heightCm = heightCm;
    _weightKg = weightKg;
    notifyListeners();
  }
}

String formatBodyMeasurement(double value) =>
    value % 1 == 0 ? value.toStringAsFixed(0) : value.toString();

Future<void> showBodyMeasurementsDialog(
  BuildContext context,
  BodyMeasurements measurements,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _BodyMeasurementsDialog(measurements: measurements),
);

class _BodyMeasurementsDialog extends StatefulWidget {
  const _BodyMeasurementsDialog({required this.measurements});

  final BodyMeasurements measurements;

  @override
  State<_BodyMeasurementsDialog> createState() =>
      _BodyMeasurementsDialogState();
}

class _BodyMeasurementsDialogState extends State<_BodyMeasurementsDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _height;
  late final TextEditingController _weight;
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    final height = widget.measurements.heightCm;
    final weight = widget.measurements.weightKg;
    _height = TextEditingController(
      text: height == null ? '' : formatBodyMeasurement(height),
    );
    _weight = TextEditingController(
      text: weight == null ? '' : formatBodyMeasurement(weight),
    );
  }

  @override
  void dispose() {
    _height.dispose();
    _weight.dispose();
    super.dispose();
  }

  double? _parse(String input) =>
      double.tryParse(input.trim().replaceAll(',', '.'));

  String? _validate(String? input, bool Function(double) valid, String range) {
    if (input == null || input.trim().isEmpty) return null;
    final value = _parse(input);
    return value != null && valid(value) ? null : '$range 입력해 주세요.';
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await widget.measurements.save(
        heightCm: _parse(_height.text),
        weightKg: _parse(_weight.text),
      );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = '저장하지 못했습니다. 다시 시도해 주세요.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('키와 체중'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('러닝 칼로리 추정에 사용하며 이 휴대전화에만 저장합니다. 지우려면 입력칸을 비워 주세요.'),
          const SizedBox(height: 12),
          TextFormField(
            controller: _height,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: '키', suffixText: 'cm'),
            validator: (input) =>
                _validate(input, BodyMeasurements.validHeight, '100~250cm 사이로'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _weight,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: '체중',
              suffixText: 'kg',
            ),
            validator: (input) =>
                _validate(input, BodyMeasurements.validWeight, '30~200kg 사이로'),
          ),
          if (_saveError case final error?) ...[
            const SizedBox(height: 12),
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.of(context).pop(),
        child: const Text('취소'),
      ),
      FilledButton(onPressed: _saving ? null : _save, child: const Text('저장')),
    ],
  );
}
