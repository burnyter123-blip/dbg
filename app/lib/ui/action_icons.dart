import 'package:flutter/widgets.dart';

import '../actions/action.dart';
import 'icons.dart';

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
    lucideByName[action.icon] ??
    _byCategory[action.category?.toLowerCase()] ??
    Lucide.zap;
