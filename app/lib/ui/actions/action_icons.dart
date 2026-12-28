import 'package:flutter/widgets.dart';

import '../../actions/action.dart';
import '../icons.dart';

const _byCategory = {
  'accounts': Lucide.user,
  'cleanup': Lucide.brushCleaning,
  'information': Lucide.info,
  'install': Lucide.package,
  'keystrokes': Lucide.keyboard,
  'network': Lucide.network,
  'printing': Lucide.printer,
  'repair': Lucide.wrench,
  'security': Lucide.shield,
  'software': Lucide.package,
  'system': Lucide.monitorCog,
  'updates': Lucide.refreshCw,
};

IconData iconOfAction(PcAction action) =>
    iconNamed(action.icon, category: action.category);

IconData iconNamed(String? name, {String? category}) =>
    lucideByName[name] ?? _byCategory[category?.toLowerCase()] ?? Lucide.zap;
