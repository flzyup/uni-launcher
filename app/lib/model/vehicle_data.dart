import 'appearance.dart';
import '../l10n/uni_l10n.dart';

/// Resolves the brand & vehicle model string from live `native['vehicle']`
/// metadata (`displayName`, or `brand` + `model`), falling back to [fallback]
/// when the vehicle bus / Device API has not reported an identity.
String vehicleHeaderTitle(
  Map<String, dynamic> native, {
  String fallback = Appearance.defaultDesktopName,
}) {
  final vehicle =
      native['vehicle'] is Map ? native['vehicle'] as Map : const {};
  String clean(Object? v) =>
      v is String ? v.replaceAll(RegExp(r'[\r\n]'), ' ').trim() : '';
  final display = clean(vehicle['displayName']);
  if (display.isNotEmpty) return String.fromCharCodes(display.runes.take(24));
  final brand = clean(vehicle['brand']);
  final model = clean(vehicle['model']);
  if (brand.isNotEmpty && model.isNotEmpty) {
    final text = model.toUpperCase().startsWith(brand.toUpperCase())
        ? model
        : '$brand / $model';
    return String.fromCharCodes(text.runes.take(24));
  }
  if (brand.isNotEmpty) return String.fromCharCodes(brand.runes.take(24));
  if (model.isNotEmpty) return String.fromCharCodes(model.runes.take(24));
  return fallback;
}

/// Returns the active top-bar brand/model title: uses the user's explicit
/// custom name if customized, otherwise automatically reads from vehicle info.
String resolveDesktopName(Appearance appearance, Map<String, dynamic> native) {
  if (appearance.desktopName != Appearance.defaultDesktopName) {
    return appearance.desktopName;
  }
  return vehicleHeaderTitle(native);
}

/// A field is usable only while its own read is valid and fresh.
class VehicleField {
  final Object? value;
  final String unit, source;
  final bool valid;
  const VehicleField(
      {this.value, this.unit = '', this.source = '', this.valid = false});
  factory VehicleField.fromNative(Map<String, dynamic> native, String key,
      {int? nowMs}) {
    final vehicle =
        native['vehicle'] is Map ? native['vehicle'] as Map : const {};
    final fields =
        vehicle['fields'] is Map ? vehicle['fields'] as Map : const {};
    final field = fields[key] is Map ? fields[key] as Map : const {};
    final timestamp = (field['updatedAtMs'] as num?)?.toInt() ?? 0;
    final age = (nowMs ?? DateTime.now().millisecondsSinceEpoch) - timestamp;
    final isDrivingOrFuel = const [
      'speed',
      'odometer',
      'range',
      'maintenanceMileage',
      'fuelPercent',
      'fuelLiters',
      'batteryPercent',
      'pm25',
      'aqi',
      'pressureFrontLeft',
      'pressureFrontRight',
      'pressureRearLeft',
      'pressureRearRight',
    ].contains(key);
    final rawVal = field['value'];
    final isPressure = key.startsWith('pressure');
    final validPressure = !isPressure || (rawVal is num && rawVal >= 0.5 && rawVal <= 4.5);
    final valid = vehicle['connected'] == true &&
        field['valid'] == true &&
        validPressure &&
        timestamp > 0 &&
        age >= -1000 &&
        (isDrivingOrFuel || age <= 5000);
    return VehicleField(
        value: valid ? field['value'] : null,
        unit: '${field['unit'] ?? ''}',
        source: '${field['source'] ?? ''}',
        valid: valid);
  }
  String display({int decimals = 1}) => !valid
      ? '—'
      : value is num
          ? (value as num).toStringAsFixed(decimals)
          : value == true
              ? l10n('开启')
              : value == false
                  ? l10n('关闭')
                  : '$value';
}

/// A valid reading and a matching writable capability are both required.
/// In-flight command pending state does not revoke capability (which would flash
/// active/selected controls to disabled styling); overlapping live taps are
/// guarded cleanly at dispatch time.
bool climateWritable(Map<String, dynamic> native, String key) {
  if (native['demo'] == true) return true;
  final vehicle =
      native['vehicle'] is Map ? native['vehicle'] as Map : const {};
  final capabilities = vehicle['climateCapabilities'] is Map
      ? vehicle['climateCapabilities'] as Map
      : const {};
  final capability =
      capabilities[key] is Map ? capabilities[key] as Map : const {};
  final field = VehicleField.fromNative(native, key);
  final powerOffFallback = key == 'power' &&
      vehicle['connected'] == true &&
      capability['supported'] == true &&
      (native['climate'] is Map ? native['climate'] as Map : const {})['power'] == false;
  return capability['writable'] == true &&
      (field.valid || powerOffFallback);
}

bool isClimateCommandAction(String action) => const {
      'temp-up',
      'temp-down',
      'fan-up',
      'fan-down',
      'climate-power',
      'climate-mode',
      'climate-blowing',
      'seat-heat',
      'seat-vent',
    }.contains(action);

bool vehicleCommandPending(Map<String, dynamic> native) {
  final vehicle =
      native['vehicle'] is Map ? native['vehicle'] as Map : const {};
  final command =
      vehicle['lastCommand'] is Map ? vehicle['lastCommand'] as Map : const {};
  return command['status'] == 'queued' || command['status'] == 'sent';
}

String vehicleCommandLabel(Map<String, dynamic> native) {
  final vehicle =
      native['vehicle'] is Map ? native['vehicle'] as Map : const {};
  final command =
      vehicle['lastCommand'] is Map ? vehicle['lastCommand'] as Map : const {};
  return switch (command['status']) {
    'queued' || 'sent' => l10n('正在等待车辆确认…'),
    'confirmed' => l10n('已同步车辆状态'),
    'unchanged' => l10n('当前已是所选状态'),
    'failed' || 'timeout' || 'cancelled' => l10n('车辆未确认，请稍后重试'),
    _ => '',
  };
}
