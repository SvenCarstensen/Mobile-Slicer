/// Synthetic Snapmaker U1 Moonraker status. The previous job used a different
/// logical-to-physical mapping. T1 retains a color while no filament is loaded.
Map<String, Object?> u1FilamentResponse({
  List<Object?> materials = const ['PETG', 'ABS', 'TPU', 'PLA'],
  List<Object?> colors = const ['32a1B8FF', 'DF4251FF', '2A20E980', '006F17FF'],
  List<Object?> loaded = const [true, false, true, true],
}) => {
  'result': {
    'eventtime': 1999.23,
    'status': {
      'print_task_config': {
        'filament_type': materials,
        'filament_color_rgba': colors,
        'filament_exist': loaded,
        'extruder_map_table': [2, 0, 3, 1, ...List.filled(28, 0)],
      },
    },
  },
};
