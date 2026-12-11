import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_launcher/controller/launcher_controller.dart';
import 'package:uni_launcher/launcher_app.dart';
import 'package:uni_launcher/model/appearance.dart';
import 'package:uni_launcher/model/seat_control.dart';
import 'package:uni_launcher/model/vehicle_data.dart';
import 'package:uni_launcher/widgets/choice_button.dart';
import 'package:uni_launcher/widgets/climate_panel.dart';
import 'fake_gateway.dart';

Map<String, dynamic> _liveVehicleState({
  required int nowMs,
  Map<String, dynamic>? lastCommand,
  bool blowingValid = true,
}) {
  return {
    'connected': true,
    'writable': true,
    'climateCapabilities': {
      for (final k in [
        'left',
        'right',
        'fan',
        'power',
        'auto',
        'ac',
        'recirc',
        'sync',
        'blowing',
      ])
        k: {'supported': true, 'readable': true, 'writable': true},
    },
    'seatCapabilities': {
      for (final k in ['driverHeat', 'driverVent', 'passengerHeat'])
        k: {'supported': true, 'readable': true, 'writable': true},
    },
    'fields': {
      'left': {'valid': true, 'value': 22.5, 'updatedAtMs': nowMs},
      'right': {'valid': true, 'value': 22.5, 'updatedAtMs': nowMs},
      'fan': {'valid': true, 'value': 'auto', 'updatedAtMs': nowMs},
      'power': {'valid': true, 'value': true, 'updatedAtMs': nowMs},
      'auto': {'valid': true, 'value': true, 'updatedAtMs': nowMs},
      'ac': {'valid': true, 'value': true, 'updatedAtMs': nowMs},
      'recirc': {'valid': true, 'value': false, 'updatedAtMs': nowMs},
      'sync': {'valid': true, 'value': false, 'updatedAtMs': nowMs},
      'blowing': blowingValid
          ? {'valid': true, 'value': 'auto', 'updatedAtMs': nowMs}
          : {'valid': false, 'updatedAtMs': nowMs},
      'driverHeat': {'valid': true, 'value': 2, 'updatedAtMs': nowMs},
      'driverVent': {'valid': true, 'value': 0, 'updatedAtMs': nowMs},
      'passengerHeat': {'valid': true, 'value': 1, 'updatedAtMs': nowMs},
    },
    if (lastCommand != null) 'lastCommand': lastCommand,
  };
}

void main() {
  testWidgets(
      'live climate and seat controls keep active highlights during pending command without duplicate sends',
      (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    final g = FakeGateway();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    g.state['demo'] = false;
    g.state['climate'] = {
      'left': 22.5,
      'right': 22.5,
      'fan': 'auto',
      'power': true,
      'auto': true,
      'ac': true,
      'recirc': false,
      'sync': false,
      'blowing': 'auto',
      'driverHeat': 2,
      'driverVent': 0,
      'passengerHeat': 1,
    };
    g.state['vehicle'] = _liveVehicleState(nowMs: nowMs);

    final c = LauncherController(g);
    await c.initialize();
    c.setAppearance(const Appearance(themeStyle: 'nocturne', mode: 'dark'),
        save: false);
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
      await g.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });

    await t.pumpWidget(LauncherApp(controller: c));
    await t.pumpAndSettle();

    showClimatePanel(t.element(find.byKey(const ValueKey('climate'))), c);
    await t.pumpAndSettle();

    // Tap A/C pill in live mode.
    await t.tap(find.byKey(const ValueKey('climate-mode-ac')));
    await t.pump();
    expect(g.commands.length, 1);
    expect(g.commands.last['action'], 'climate-mode');

    // Simulate OfficialCarReader transitioning lastCommand to queued/sent:
    // stabilized valid fields keep all controls writable & selected.
    for (final status in ['queued', 'sent']) {
      g.state['vehicle'] = _liveVehicleState(
        nowMs: nowMs,
        lastCommand: {'id': 1, 'field': 'ac', 'status': status},
      );
      g.stream.add(Map.of(g.state));
      await t.pump();

      expect(vehicleCommandPending(c.native.value), isTrue);
      for (final key in ['ac', 'auto', 'recirc', 'sync', 'power', 'blowing']) {
        expect(climateWritable(c.native.value, key), isTrue, reason: '$status:$key');
      }
      expect(SeatControlState.fromNative(c.native.value, 'driverHeat').writable,
          isTrue);
      expect(SeatControlState.fromNative(c.native.value, 'driverHeat').level, 2);

      // Mode pills & airflow buttons stay interactive + selected (never stripped to disabled/gray).
      final acBtn =
          t.widget<ChoiceButton>(find.byKey(const ValueKey('climate-mode-ac')));
      final autoBtn = t.widget<ChoiceButton>(
          find.byKey(const ValueKey('climate-mode-auto')));
      final blowingAutoBtn = t.widget<ChoiceButton>(
          find.byKey(const ValueKey('climate-airflow-0')));
      expect(acBtn.onPressed, isNotNull);
      expect(acBtn.selected, isTrue);
      expect(autoBtn.onPressed, isNotNull);
      expect(autoBtn.selected, isTrue);
      expect(blowingAutoBtn.onPressed, isNotNull);
      expect(blowingAutoBtn.selected, isTrue);

      // Seat buttons remain enabled so their active fill stays intact.
      final heat2 = t.widget<OutlinedButton>(
          find.byKey(const ValueKey('seat-driverHeat-2')));
      expect(heat2.onPressed, isNotNull);
    }

    // Even if fields.blowing transiently invalidates, retained climate['blowing'] keeps selection.
    g.state['vehicle'] = _liveVehicleState(
      nowMs: nowMs,
      blowingValid: false,
      lastCommand: {'id': 1, 'field': 'ac', 'status': 'sent'},
    );
    g.stream.add(Map.of(g.state));
    await t.pump();
    expect(
        t
            .widget<ChoiceButton>(
                find.byKey(const ValueKey('climate-airflow-0')))
            .selected,
        isTrue);

    // Overlapping tap while pending must NOT trigger another backend command.
    await t.tap(find.byKey(const ValueKey('climate-mode-auto')));
    await t.pump();
    expect(g.commands.length, 1);

    // Confirm transitions clear pending guard so subsequent commands go through.
    g.state['climate'] = {...g.state['climate'] as Map, 'ac': false};
    g.state['vehicle'] = _liveVehicleState(
      nowMs: nowMs,
      lastCommand: {'id': 1, 'field': 'ac', 'status': 'confirmed'},
    );
    (g.state['vehicle'] as Map)['fields']['ac'] = {
      'valid': true,
      'value': false,
      'updatedAtMs': nowMs,
    };
    g.stream.add(Map.of(g.state));
    await t.pump();

    expect(vehicleCommandPending(c.native.value), isFalse);
    expect(
        t
            .widget<ChoiceButton>(
                find.byKey(const ValueKey('climate-mode-ac')))
            .selected,
        isFalse);
    await t.tap(find.byKey(const ValueKey('climate-mode-auto')));
    await t.pump();
    expect(g.commands.length, 2);
    expect(g.commands.last['value'], 'auto');
    expect(t.takeException(), isNull);
  });
}
