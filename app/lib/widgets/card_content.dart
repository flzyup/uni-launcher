import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../controller/launcher_controller.dart';
import '../model/card_layout.dart';
import '../model/music_card_spec.dart';
import '../theme/design_tokens.dart';
import '../theme/launcher_theme.dart';
import 'clock_card.dart';
import 'clock_weather_card.dart';
import 'account_details_sheet.dart';
import 'choice_button.dart';
import 'glass_surface.dart';
import 'launcher_dialog.dart';
import 'liquid_material.dart';
import 'liquid_press.dart';
import 'dock_window_scope.dart';
import 'page_transition.dart';
import 'canvas_scope.dart';
import 'uni_icon.dart';
import 'lyrics_view.dart';
import 'media_progress.dart';
import 'embedded_navigation.dart';
import 'recent_tasks_panel.dart';
import 'media_artwork.dart';
import 'artwork_backdrop.dart';
import 'artwork_palette.dart';
import 'marquee_text.dart';
import 'audio_spectrum.dart';
import 'music_action_buttons.dart';
import 'music_app_picker.dart';
import 'weather_icon.dart';
import 'weather_details_sheet.dart';
import 'vehicle_cards.dart';
import 'vehicle_visuals.dart';
import 'official_card_entry.dart';
import 'native_slice_builder.dart';
import '../model/weather_condition.dart';
import '../model/vehicle_data.dart';
import '../model/traffic_light.dart';
import '../model/simulation_mode.dart';
import 'traffic_light_card.dart';
import 'shortcut_grid_picker.dart';
import 'tap_feedback.dart';

import '../l10n/uni_l10n.dart';

export 'vehicle_visuals.dart' show CardRing, TireDiagram, VehicleDoorSnapshot;

part 'card_content_music.dart';
part 'card_content_navigation.dart';
part 'card_content_oem.dart';
part 'card_content_panels.dart';
part 'music_player_page.dart';

Map<String, dynamic> mapOf(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};

// Retained for callers using the original public IconData API.
IconData cardIcon(String type) =>
    const <String, IconData>{
      'nav': Icons.navigation_outlined,
      'trafficLight': Icons.traffic_outlined,
      'music': Icons.music_note_outlined,
      'weather': Icons.cloud_outlined,
      'calendar': Icons.calendar_month_outlined,
      'member': Icons.person_outline,
      'cleanup': Icons.cleaning_services_outlined,
      'tpms': Icons.tire_repair_outlined,
      'body': Icons.directions_car_outlined,
      'battery': Icons.battery_std_outlined,
      'fuel': Icons.local_gas_station_outlined,
      'air': Icons.air,
      'ride': Icons.local_taxi_outlined,
      'clock': Icons.schedule,
      'clockWeather': Icons.wb_cloudy_outlined,
      'shortcuts': Icons.apps,
      'vehicle': Icons.directions_car_outlined,
    }[type] ??
    Icons.apps;

String cardSymbol(String type) =>
    const {
      'trafficLight': 'traffic-light',
      'weather': 'cloud',
      'clockWeather': 'clock',
      'calendar': 'calendar',
      'member': 'user',
      'cleanup': 'broom',
      'tpms': 'tire',
      'body': 'car',
      'battery': 'battery',
      'fuel': 'fuel',
      'air': 'air',
      'vehicle': 'car',
      'shortcuts': 'apps',
    }[type] ??
    type;

final _navCardKeys = Expando<Map<String, GlobalKey>>('embeddedNavCardKeys');

GlobalKey _navCardKey(LauncherController controller, String cardId) =>
    (_navCardKeys[controller] ??= <String, GlobalKey>{})
        .putIfAbsent(cardId, () => GlobalKey(debugLabel: 'nav-$cardId'));

class CardContent extends StatelessWidget {
  final LauncherCard card;
  final LauncherController controller;
  const CardContent({super.key, required this.card, required this.controller});
  static Object? _selectForCard(String type, Map<String, dynamic> native) {
    final vehicle = native['vehicle'];
    final vMap = vehicle is Map ? vehicle : null;
    final vFields = vMap?['fields'] is Map ? vMap!['fields'] as Map : null;
    switch (type) {
      case 'nav':
        return [
          native['demo'],
          native['navigation'],
          native['apps'],
          native['appNames'],
          native['integrationPreferences'],
        ];
      case 'trafficLight':
        final nav = native['navigation'];
        final navMap = nav is Map ? nav : null;
        return [
          native['demo'],
          native['trafficLights'],
          navMap?['package'],
          navMap?['label'],
          navMap?['installed'],
          native['appNames'],
        ];
      case 'music':
        return [
          native['demo'],
          native['mediaDemo'],
          native['media'],
          native['apps'],
          native['appNames'],
          native['integrationPreferences'],
        ];
      case 'weather':
      case 'clockWeather':
        return [native['demo'], native['weather']];
      case 'calendar':
        return [native['demo'], native['calendar']];
      case 'member':
        final status = native['systemStatus'];
        return [
          native['demo'],
          status is Map ? status['account'] : null,
        ];
      case 'cleanup':
        final status = native['systemStatus'];
        return [
          native['demo'],
          status is Map ? status['memory'] : null,
        ];
      case 'battery':
        return [
          native['demo'],
          vMap?['connected'],
          vMap?['powertrain'],
          vMap?['fuelCapacity'],
          vFields?['batteryPercent'],
          vFields?['fuelPercent'],
          vFields?['fuelLiters'],
          vFields?['range'],
          vFields?['odometer'],
          vFields?['driveMode'],
          vFields?['energyFlow'],
        ];
      case 'fuel':
        return [
          native['demo'],
          vMap?['connected'],
          vMap?['fuelCapacity'],
          vFields?['fuelPercent'],
          vFields?['fuelLiters'],
          vFields?['range'],
          vFields?['odometer'],
        ];
      case 'air':
        final climate = native['climate'];
        final cMap = climate is Map ? climate : null;
        return [
          native['demo'],
          vMap?['connected'],
          vFields?['aqi'],
          vFields?['pm25'],
          vFields?['left'],
          vFields?['power'],
          vFields?['auto'],
          vFields?['ac'],
          cMap?['power'],
          cMap?['auto'],
          cMap?['ac'],
        ];
      case 'vehicle':
        return [
          native['demo'],
          vMap?['connected'],
          vFields?['speed'],
          vFields?['odometer'],
          vFields?['range'],
          vFields?['maintenanceMileage'],
        ];
      case 'tpms':
      case 'body':
        return [
          native['demo'],
          vMap?['connected'],
          vFields?['pressureFrontLeft'],
          vFields?['pressureFrontRight'],
          vFields?['pressureRearLeft'],
          vFields?['pressureRearRight'],
          vFields?['doorFrontLeft'],
          vFields?['doorFrontRight'],
          vFields?['doorRearLeft'],
          vFields?['doorRearRight'],
          vFields?['tailgateOpen'],
          vFields?['hoodOpen'],
        ];
      case 'shortcuts':
        return [native['apps'], native['appNames']];
      case 'clock':
        return null;
      default:
        return native['demo'];
    }
  }

  @override
  Widget build(BuildContext context) {
    // 音乐卡不跟某一页绑死：页不在画上，或全局播放器已经盖住桌面时，
    // 连媒体订阅一起拆掉，避免藏在 Offstage 里继续刷新。
    if (card.type == 'music') {
      final painted = DesktopPagePainted.of(context);
      EmbeddedContentPolicy.visibleOf(context);
      if (!painted || controller.musicDialogOpen) {
        return const SizedBox.shrink();
      }
    }
    return NativeSliceBuilder(
        valueListenable: controller.native,
        select: (native) => _selectForCard(card.type, native),
        builder: (context, native) => switch (card.type) {
          'trafficLight' => TrafficLightCard(
              snapshot: TrafficLightSnapshot.fromNative(native),
              title: l10n(card.title),
              editing: controller.editing,
              sourceLabel: controller.appName({
                'package': mapOf(native['navigation'])['package'],
                'label': mapOf(native['navigation'])['label'] ?? '地图导航',
              }),
              onOpenMap: mapOf(native['navigation'])['installed'] == true
                  ? () => controller.command('launch-navigation')
                  : null),
          'nav' => native['navigation'] is Map
              ? EmbeddedNavigationCard(
                  key: EmbeddedContentPolicy.allowed(context)
                      ? _navCardKey(controller, card.id)
                      : null,
                  controller: controller,
                  navigation: mapOf(native['navigation']))
              : native['demo'] == true
                  ? const _NavigationDemo()
                  : _NavigationWaiting(card: card, controller: controller),
          'music' =>
            _MusicCard(card: card, controller: controller, state: native),
          'weather' => _WeatherCard(
              card: card,
              controller: controller,
              demo: native['demo'] == true,
              native: native,
              editing: controller.editing),
          'calendar' => OfficialCardEntry(
              type: 'calendar',
              label: '日历',
              controller: controller,
              child: _OemCard(
                  card: card,
                  controller: controller,
                  demo: native['demo'] == true)),
          'clock' => ClockCard(title: l10n(card.title)),
          'clockWeather' => _ClockWeatherCardEntry(
              card: card, controller: controller, native: native),
          'battery' => BatteryCard(native: native, title: l10n(card.title)),
          'fuel' => FuelCard(native: native, title: l10n(card.title)),
          'air' => AirQualityCard(
              native: native,
              title: l10n(card.title == '空气质量' ? '车内空气' : card.title)),
          'vehicle' => DrivingInfoCard(
              native: native,
              title: l10n(const ['车辆信息', '行驶信息'].contains(card.title)
                  ? '行车信息'
                  : card.title)),
          'body' => _BodyCard(card: card, native: native),
          'shortcuts' => _ShortcutCard(card: card, controller: controller),
          _ => _OemCard(
              card: card, controller: controller, demo: native['demo'] == true),
        },
      );
  }
}

class _ClockWeatherCardEntry extends StatelessWidget {
  final LauncherCard card;
  final LauncherController controller;
  final Map<String, dynamic> native;
  const _ClockWeatherCardEntry(
      {required this.card, required this.controller, required this.native});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final enabled =
        !controller.editing && clockWeatherLayoutId(card.layout) != 'clock';
    return Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(s.radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            key: const ValueKey('clock-weather-card-open'),
            borderRadius: BorderRadius.circular(s.radius),
            highlightColor: s.accent.withValues(alpha: .12),
            hoverColor: s.accent.withValues(alpha: .05),
            focusColor: s.accent.withValues(alpha: .08),
            splashColor: s.accent.withValues(alpha: .10),
            onTap:
                enabled ? () => showWeatherDetails(context, controller) : null,
            child: ClockWeatherCard(
                card: card, native: native, editing: controller.editing)));
  }
}

/// Only undersized grids use a smaller fitted canvas. Default sizes retain the
/// exact design measurements; even the 64 px edit strip leaves no overflowing row.
class _CardCanvas extends StatelessWidget {
  final Widget child;
  final double minWidth, minHeight;
  final bool padded;
  const _CardCanvas(
      {required this.child,
      this.minWidth = 340,
      this.minHeight = 240,
      this.padded = true});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final width = math.max(box.maxWidth, Design.px(minWidth));
        final height = math.max(box.maxHeight, Design.px(minHeight));
        final content = padded
            ? Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: Design.px(30), vertical: Design.px(26)),
                child: child)
            : child;
        if (width == box.maxWidth && height == box.maxHeight) return content;
        return FittedBox(
            fit: BoxFit.contain,
            alignment: Alignment.center,
            child: SizedBox(width: width, height: height, child: content));
      });
}

class _Heading extends StatelessWidget {
  final String title;
  const _Heading(this.title);

  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    return Text(l10n(title),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
            fontSize: Design.px(14.5),
            height: 1.2,
            fontWeight: FontWeight.w500,
            letterSpacing: Design.px(1.6),
            color: s.muted));
  }
}

class _OpenCardButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool compact;
  const _OpenCardButton(this.label,
      {required this.onTap, this.compact = false});
  @override
  Widget build(BuildContext context) {
    final s = SurfaceStyle.of(context);
    final arrow = UniIcon('arrow-right', size: Design.px(22), color: s.text);
    return DesignCardActionButton(
        height: Design.px(compact ? 45 : 56),
        padding: EdgeInsets.symmetric(horizontal: Design.px(12)),
        textStyle: TextStyle(fontSize: Design.px(compact ? 18 : 20)),
        onPressed: onTap,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(
              child: Text(l10n(label), maxLines: 1, overflow: TextOverflow.ellipsis)),
          SizedBox(width: Design.px(10)),
          arrow,
        ]));
  }
}
