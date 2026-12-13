import 'dart:math' as math;

/// 负一屏（壁纸专属屏）中心氛围展示模式。
enum MinusOneCenterMode {
  none('none', '纯壁纸'),
  showroom('showroom', '3D车模'),
  lyrics('lyrics', '悬浮歌词'),
  spectrum('spectrum', '实时频谱');

  final String id;
  final String label;
  const MinusOneCenterMode(this.id, this.label);

  static MinusOneCenterMode fromId(Object? raw) {
    final text = raw?.toString();
    for (final mode in values) {
      if (mode.id == text) return mode;
    }
    return MinusOneCenterMode.showroom;
  }
}

/// 负一屏悬浮歌词呈现样式：标准居中、整句 3D 纵深走廊、逐字 3D 波浪、粒子聚散。
enum MinusOneLyricStyle {
  standard('standard', '标准居中'),
  spatial3d('spatial3d', '整句3D'),
  glyphCloud3d('glyphCloud3d', '逐字3D'),
  particleMorph('particleMorph', '粒子聚散');

  final String id;
  final String label;
  const MinusOneLyricStyle(this.id, this.label);

  static MinusOneLyricStyle fromId(Object? raw) {
    final text = raw?.toString();
    for (final style in values) {
      if (style.id == text) return style;
    }
    return MinusOneLyricStyle.standard;
  }
}

/// 负一屏底部紧凑卡片规格。横向总宽 12 格，单行固定紧凑高度。
class CompactWidgetSpec {
  final String type;
  final String label;
  final String description;
  final int defaultSpan;
  final int minSpan;
  final int maxSpan;

  const CompactWidgetSpec({
    required this.type,
    required this.label,
    required this.description,
    required this.defaultSpan,
    required this.minSpan,
    required this.maxSpan,
  });
}

const compactWidgetSpecs = <CompactWidgetSpec>[
  CompactWidgetSpec(
    type: 'trafficLight',
    label: '红绿灯',
    description: '多方向灯态与倒计时',
    defaultSpan: 3,
    minSpan: 3,
    maxSpan: 3,
  ),
  CompactWidgetSpec(
    type: 'music',
    label: '迷你音乐',
    description: '封面、曲目进度与播控',
    defaultSpan: 3,
    minSpan: 3,
    maxSpan: 3,
  ),
  CompactWidgetSpec(
    type: 'mediaSources',
    label: '媒体源',
    description: '快速切换蓝牙、在线音乐、USB 和收音机',
    defaultSpan: 3,
    minSpan: 3,
    maxSpan: 3,
  ),
  CompactWidgetSpec(
    type: 'shortcuts',
    label: '快捷应用',
    description: '常用应用一键直达',
    defaultSpan: 3,
    minSpan: 3,
    maxSpan: 3,
  ),
  CompactWidgetSpec(
    type: 'tpms',
    label: '轮胎胎压',
    description: '四轮实时胎压与异常提示',
    defaultSpan: 3,
    minSpan: 3,
    maxSpan: 3,
  ),
  CompactWidgetSpec(
    type: 'doors',
    label: '车门信息',
    description: '车门、尾门与前舱开关状态',
    defaultSpan: 3,
    minSpan: 3,
    maxSpan: 3,
  ),
  CompactWidgetSpec(
    type: 'clockWeather',
    label: '时钟天气',
    description: '当前时间、日期与城市天气',
    defaultSpan: 3,
    minSpan: 3,
    maxSpan: 3,
  ),
  CompactWidgetSpec(
    type: 'vehicle',
    label: '续航车况',
    description: '电量/油量、续航与总里程',
    defaultSpan: 3,
    minSpan: 3,
    maxSpan: 3,
  ),
];

CompactWidgetSpec? compactSpecFor(String type) {
  for (final spec in compactWidgetSpecs) {
    if (spec.type == type) return spec;
  }
  return null;
}

class CompactWidgetItem {
  final String id;
  final String type;
  final int span;
  final int slot;
  final List<String> shortcutApps;

  const CompactWidgetItem({
    required this.id,
    required this.type,
    required this.span,
    this.slot = 0,
    this.shortcutApps = const [],
  });

  CompactWidgetItem copyWith({
    int? span,
    int? slot,
    List<String>? shortcutApps,
  }) =>
      CompactWidgetItem(
        id: id,
        type: type,
        span: span ?? this.span,
        slot: slot ?? this.slot,
        shortcutApps: shortcutApps ?? this.shortcutApps,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'span': span,
        'slot': slot,
        if (shortcutApps.isNotEmpty) 'shortcutApps': shortcutApps,
      };

  static CompactWidgetItem? fromJson(Object? raw, {int fallbackSlot = 0}) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    final type = raw['type']?.toString().trim() ?? '';
    final spec = compactSpecFor(type);
    if (id.isEmpty || spec == null) return null;
    final rawSpan = raw['span'] is num
        ? (raw['span'] as num).toInt()
        : spec.defaultSpan;
    final span = rawSpan.clamp(spec.minSpan, spec.maxSpan);
    final rawSlot = raw['slot'] is num
        ? (raw['slot'] as num).toInt()
        : fallbackSlot;
    final slot = rawSlot.clamp(0, MinusOneConfig.maxItems - 1);
    final apps = (raw['shortcutApps'] is List
            ? raw['shortcutApps'] as List
            : const [])
        .whereType<String>()
        .where((item) => item.isNotEmpty && item.length <= 512)
        .toSet()
        .take(12)
        .toList(growable: false);
    return CompactWidgetItem(
      id: id,
      type: type,
      span: span,
      slot: slot,
      shortcutApps: apps,
    );
  }
}

/// 负一屏完整配置：中心氛围模式 + 底部四等分固定槽位紧凑卡片列表（0~4 张，槽位 0..3 各自独立）。
class MinusOneConfig {
  static const int maxTotalSpan = 12;
  static const int slotSpan = 3;
  static const int maxItems = 4;

  final MinusOneCenterMode centerMode;
  final MinusOneLyricStyle lyricStyle;
  final bool lyricSpectrumBackdrop;
  final List<CompactWidgetItem> items;

  const MinusOneConfig({
    this.centerMode = MinusOneCenterMode.showroom,
    this.lyricStyle = MinusOneLyricStyle.standard,
    this.lyricSpectrumBackdrop = true,
    this.items = const [],
  });

  factory MinusOneConfig.defaults() => const MinusOneConfig(
        centerMode: MinusOneCenterMode.showroom,
        lyricStyle: MinusOneLyricStyle.standard,
        lyricSpectrumBackdrop: true,
        items: [
          CompactWidgetItem(id: 'm1-tl', type: 'trafficLight', span: 3, slot: 0),
          CompactWidgetItem(
              id: 'm1-weather', type: 'clockWeather', span: 3, slot: 1),
          CompactWidgetItem(
              id: 'm1-media-sources', type: 'mediaSources', span: 3, slot: 2),
          CompactWidgetItem(id: 'm1-tpms', type: 'tpms', span: 3, slot: 3),
        ],
      );

  int get usedSpan => items.fold<int>(0, (sum, item) => sum + item.span);
  int get remainingSpan => math.max(0, maxTotalSpan - usedSpan);

  CompactWidgetItem? itemAtSlot(int slot) {
    for (final item in items) {
      if (item.slot == slot) return item;
    }
    return null;
  }

  int? firstEmptySlot() {
    for (var s = 0; s < maxItems; s++) {
      if (itemAtSlot(s) == null) return s;
    }
    return null;
  }

  bool canAdd(String type) {
    final spec = compactSpecFor(type);
    return spec != null &&
        remainingSpan >= spec.minSpan &&
        firstEmptySlot() != null;
  }

  MinusOneConfig copyWith({
    MinusOneCenterMode? centerMode,
    MinusOneLyricStyle? lyricStyle,
    bool? lyricSpectrumBackdrop,
    List<CompactWidgetItem>? items,
  }) =>
      MinusOneConfig(
        centerMode: centerMode ?? this.centerMode,
        lyricStyle: lyricStyle ?? this.lyricStyle,
        lyricSpectrumBackdrop:
            lyricSpectrumBackdrop ?? this.lyricSpectrumBackdrop,
        items: items ?? this.items,
      );

  MinusOneConfig? addWidget(
    String type, {
    String? id,
    int? targetSlot,
    List<String> shortcutApps = const [],
  }) {
    final spec = compactSpecFor(type);
    if (spec == null || remainingSpan < spec.minSpan) return null;
    final slot = (targetSlot != null &&
            targetSlot >= 0 &&
            targetSlot < maxItems &&
            itemAtSlot(targetSlot) == null)
        ? targetSlot
        : firstEmptySlot();
    if (slot == null) return null;
    final span = math.min(spec.defaultSpan, remainingSpan);
    final normalizedApps = type == 'shortcuts'
        ? shortcutApps
            .where((app) => app.isNotEmpty && app.length <= 512)
            .toSet()
            .take(12)
            .toList(growable: false)
        : const <String>[];
    final item = CompactWidgetItem(
      id: id ?? 'm1-${DateTime.now().microsecondsSinceEpoch}',
      type: type,
      span: span,
      slot: slot,
      shortcutApps: normalizedApps,
    );
    final next = [...items, item]..sort((a, b) => a.slot.compareTo(b.slot));
    return copyWith(items: List.unmodifiable(next));
  }

  /// 删除卡片时保留其余卡片各自原有槽位不变，被删除位置自然留空。
  MinusOneConfig removeWidget(String id) => copyWith(
      items: items.where((item) => item.id != id).toList(growable: false));

  /// 将卡片拖放至指定槽位（0..3）：目标为空槽则直接落入、原槽留空；目标已有卡片则二者互换槽位。
  MinusOneConfig moveToSlot(String id, int targetSlot) {
    final clamped = targetSlot.clamp(0, maxItems - 1);
    final movingIndex = items.indexWhere((item) => item.id == id);
    if (movingIndex < 0) return this;
    final moving = items[movingIndex];
    if (moving.slot == clamped) return this;
    final occupant = itemAtSlot(clamped);
    final next = [
      for (final item in items)
        if (item.id == moving.id)
          item.copyWith(slot: clamped)
        else if (occupant != null && item.id == occupant.id)
          item.copyWith(slot: moving.slot)
        else
          item,
    ]..sort((a, b) => a.slot.compareTo(b.slot));
    return copyWith(items: List.unmodifiable(next));
  }

  MinusOneConfig reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= items.length ||
        newIndex < 0 ||
        newIndex >= items.length ||
        oldIndex == newIndex) {
      return this;
    }
    final slots = [for (final item in items) item.slot];
    final next = List<CompactWidgetItem>.of(items);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    final reassigned = [
      for (var i = 0; i < next.length; i++) next[i].copyWith(slot: slots[i]),
    ]..sort((a, b) => a.slot.compareTo(b.slot));
    return copyWith(items: List.unmodifiable(reassigned));
  }

  MinusOneConfig updateShortcutApps(String id, List<String> apps) {
    final normalized = apps
        .where((app) => app.isNotEmpty && app.length <= 512)
        .toSet()
        .take(12)
        .toList(growable: false);
    return copyWith(
      items: [
        for (final item in items)
          if (item.id == id && item.type == 'shortcuts')
            item.copyWith(shortcutApps: normalized)
          else
            item,
      ],
    );
  }

  MinusOneConfig updateAllShortcutApps(List<String> apps) {
    final normalized = apps
        .where((app) => app.isNotEmpty && app.length <= 512)
        .toSet()
        .take(12)
        .toList(growable: false);
    if (!items.any((item) => item.type == 'shortcuts')) return this;
    return copyWith(
      items: [
        for (final item in items)
          if (item.type == 'shortcuts')
            item.copyWith(shortcutApps: normalized)
          else
            item,
      ],
    );
  }

  Map<String, dynamic> toJson() => {
        'centerMode': centerMode.id,
        'lyricStyle': lyricStyle.id,
        'lyricSpectrumBackdrop': lyricSpectrumBackdrop,
        'items': [for (final item in items) item.toJson()],
      };

  factory MinusOneConfig.fromJson(Object? raw) {
    if (raw is! Map) return MinusOneConfig.defaults();
    final mode = MinusOneCenterMode.fromId(raw['centerMode']);
    final lyricStyle = MinusOneLyricStyle.fromId(raw['lyricStyle']);
    // 缺省打开背景频谱；只有显式写成 false 的旧存档才保持关闭。
    final lyricSpectrumBackdrop = !raw.containsKey('lyricSpectrumBackdrop') ||
        raw['lyricSpectrumBackdrop'] == true;
    if (raw['items'] is! List) {
      return MinusOneConfig.defaults().copyWith(
        centerMode: mode,
        lyricStyle: lyricStyle,
        lyricSpectrumBackdrop: lyricSpectrumBackdrop,
      );
    }
    final parsed = <CompactWidgetItem>[];
    final seen = <String>{};
    final usedSlots = <int>{};
    var total = 0;
    for (final entry in raw['items'] as List) {
      int nextFreeSlot() {
        for (var s = 0; s < maxItems; s++) {
          if (!usedSlots.contains(s)) return s;
        }
        return -1;
      }

      final fallback = nextFreeSlot();
      if (fallback < 0) break;
      final item = CompactWidgetItem.fromJson(entry, fallbackSlot: fallback);
      if (item == null || !seen.add(item.id)) continue;
      if (total + item.span > maxTotalSpan) continue;
      final slot = usedSlots.contains(item.slot) ? fallback : item.slot;
      usedSlots.add(slot);
      total += item.span;
      parsed.add(slot == item.slot ? item : item.copyWith(slot: slot));
    }
    parsed.sort((a, b) => a.slot.compareTo(b.slot));
    if (parsed.length == maxItems &&
        parsed[0].id == 'm1-tl' &&
        parsed[0].type == 'trafficLight' &&
        parsed[1].id == 'm1-weather' &&
        parsed[1].type == 'clockWeather' &&
        parsed[3].id == 'm1-tpms' &&
        parsed[3].type == 'tpms') {
      final third = parsed[2];
      final oldVehicle = third.id == 'm1-vehicle' && third.type == 'vehicle';
      final emptyShortcuts = third.id == 'm1-shortcuts' &&
          third.type == 'shortcuts' &&
          third.shortcutApps.isEmpty;
      if (oldVehicle || emptyShortcuts) {
        parsed[2] = MinusOneConfig.defaults().items[2];
      }
    }
    return MinusOneConfig(
      centerMode: mode,
      lyricStyle: lyricStyle,
      lyricSpectrumBackdrop: lyricSpectrumBackdrop,
      items: List.unmodifiable(parsed),
    );
  }
}
