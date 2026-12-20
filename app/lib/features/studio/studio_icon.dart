import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:plate_studio/store_client.dart';

const studioAccent = Color(0xff79e4c1);
const studioAccentSurface = Color(0xff25594d);
const studioCanvas = Color(0xff0b1721);
const studioChrome = Color(0xff101e29);
const studioPanel = Color(0xff152735);
const studioRaised = Color(0xff1b3040);
const studioField = Color(0xff102330);
const studioOutline = Color(0xff527280);
const studioDivider = Color(0xff304b5b);
const studioSelection = Color(0xff234638);
const studioText = Color(0xffe8f4f4);
const studioMutedText = Color(0xffb0c7ca);
const studioChanged = Color(0xfff4c190);
const studioErrorSurface = Color(0xff612f31);

const _materialIcons = {
  'toolbar': {
    'add': Icons.file_upload_outlined,
    'add_plate': Icons.add_box_outlined,
    'orient': Icons.explore_outlined,
    'arrange': Icons.dashboard_customize_outlined,
    'instance_add': Icons.library_add_outlined,
    'instance_remove': Icons.remove_circle_outline,
    'split_objects': Icons.call_split,
    'split_parts': Icons.grid_view_outlined,
    'variable_layer_height': Icons.stacked_bar_chart,
    'move': Icons.open_with,
    'rotate': Icons.rotate_right,
    'scale': Icons.aspect_ratio,
    'lay_on_face': Icons.vertical_align_bottom,
    'cut': Icons.content_cut,
    'mesh_boolean': Icons.join_inner,
    'support_paint': Icons.format_paint_outlined,
    'seam_paint': Icons.gesture,
    'fuzzy_skin_paint': Icons.grain,
    'color_paint': Icons.palette_outlined,
    'texture_displacement': Icons.texture,
    'text_shape': Icons.text_fields,
    'measure': Icons.straighten,
    'assemble': Icons.extension_outlined,
    'brim_ears': Icons.control_point_duplicate,
    'assembly_view': Icons.view_in_ar,
  },
  'plate': {
    'close': Icons.close,
    'orient': Icons.explore_outlined,
    'arrange': Icons.dashboard_customize_outlined,
    'locked': Icons.lock_outline,
    'unlocked': Icons.lock_open,
    'settings': Icons.settings_outlined,
  },
  'filament': {
    'filament': Icons.donut_large,
    'delete_filament': Icons.remove_circle_outline,
    'add_filament': Icons.add_circle_outline,
    'ams_fila_sync': Icons.sync,
    'menu_filament': Icons.account_tree_outlined,
    'settings': Icons.tune,
    'edit': Icons.edit_outlined,
  },
};

Widget studioIcon(
  String group,
  String name, {
  required double size,
  Color? color,
  Color? storeColor,
  bool excludeFromSemantics = false,
}) {
  if (storeClient) {
    final icon = _materialIcons[group]![name]!;
    return Icon(icon, size: size, color: storeColor ?? color ?? studioText);
  }
  return SvgPicture.asset(
    'assets/icons/$group/$name.svg',
    width: size,
    height: size,
    colorFilter: color == null
        ? null
        : ColorFilter.mode(color, BlendMode.srcIn),
    excludeFromSemantics: excludeFromSemantics,
  );
}
