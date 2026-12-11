// Tester advice 25 (owner 2026-12-11, "అవును, పాత పేజీలు రెండు దశల్లో తీసేయండి"): the old `?full=1` pages go away in two
// stages (design docs/designs/old-pages-removal/). Stage 1 removed the pages the 3-step page already covers; stage 2
// moves the missing parts into the 3-step pages and then removes the rest. This test keeps a removed old page from
// coming back, and lets the old-page hooks only SHRINK: when a stage-2 page loses its old page, lower (or delete) its
// number below. After stage 2 the map is empty.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Old-page hooks still allowed per file (stage 2 not done yet). Code lines only, comments are not counted.
const _allowedHooks = <String, int>{
  'lib/features/pos/presentation/pos_routes.dart': 1,
  'lib/features/steps/presentation/people_steps_screens.dart': 2,
};

/// Stage 1 (and each stage-2 group as it lands): these routes always open the 3-step page; `?full=1` does nothing.
const _stage1Routes = <String>[
  '/me/bills',
  '/me/payment-methods',
  '/order-desk/enter',
  '/order-desk/track/:oid',
  '/desk/:id/settings',
  '/desk/:id/qr',
  '/pos',
  '/crm',
  '/me/deliveries',
  '/me/branches',
  '/hire',
  '/pos/:id/agents',
  '/pos/:id/agents/:agent',
  '/me/agent',
  '/pos/:id/crm/complaint/:cid',
  '/pos/:id/catalogue',
  '/pos/:id/dues',
  '/pos/:id/invoices',
  '/pos/:id/invoice/:iid',
  '/pos/:id/kitchen',
  '/pos/:id/purchase/new',
  '/pos/:id/purchase-orders',
  '/pos/:id/printer',
  '/pos/:id/selfshop',
  '/pos/:id/selfshop/:sid',
  '/shop-scan',
  '/biz/:id/money/cashbook',
  '/biz/:id/reports/settings',
  '/biz/:id/staff/checkin',
  '/biz/:id/staff/setup',
  // Stage 2, group 1 (bills).
  '/bills/:id',
  '/biz/:id/money/history',
  // Stage 2, group 9b (my work).
  '/me/work',
  // Stage 2, group 11 (small ones).
  '/pos/:id/collect',
  '/biz/:id/money/dues',
  '/biz/:id/menu/section/:name',
  '/me/dues',
  '/pos/:id/stock-report',
  '/pos/:id/day',
  '/biz/:id/reports',
  '/biz/:id/reports/day',
  '/desk/:id/menu',
  '/biz/:id/menu',
  '/pos/:id/tables',
  '/pos/:id/order/:oid',
  // Stage 2, group 2a (sales).
  '/desk/:id/sales',
  // Stage 2, group 2b (customer order page).
  '/order-desk',
  // Stage 2, group 2c (shop live orders).
  '/desk/:id',
  // Stage 2, group 8 (quick bill).
  '/me/business/:id/bill',
  // Stage 2, group 4 (items).
  '/pos/:id/items',
  '/pos/:id/item/:pid',
  // Stage 2, group 9a (bookings, monthly, jobs).
  '/biz/:id/bookings',
  '/biz/:id/monthly',
  '/biz/:id/jobs',
  // Stage 2, group 5b (suppliers).
  '/pos/:id/suppliers',
  '/pos/:id/suppliers/:sid',
  // Stage 2, group 5a (customers + GST).
  '/pos/:id/customers',
  '/pos/:id/customers/:cid',
  '/pos/:id/crm/customer/:cid',
  '/pos/:id/gst',
  // Stage 2, group 6 (staff).
  '/pos/:id/staff',
  '/biz/:id/staff/person/:ref',
  '/biz/:id/staff/today',
  '/biz/:id/staff/salary',
  // Stage 2, group 10 (CRM).
  '/pos/:id/crm',
  '/pos/:id/crm/leads',
  '/pos/:id/crm/lead/:lid',
];

/// The old classes removed in stage 1: none may come back.
const _removedClasses = <String>[
  'AskodoxMyBillsScreen',
  'AskodoxMyPaymentMethodsScreen',
  'AskodoxOrderCodeScreen',
  'AskodoxOrderTrackScreen',
  'AskodoxDeskSettingsScreen',
  'AskodoxDeskQrScreen',
  'AskodoxPosHomeScreen',
  'AskodoxCrmEntryScreen',
  'AskodoxMyDeliveriesScreen',
  'AskodoxBranchesScreen',
  'AskodoxHireScreen',
  'AskodoxPosAgentsScreen',
  'AskodoxPosAgentScreen',
  'AskodoxBuyerAgentScreen',
  'AskodoxPosCrmComplaintScreen',
  'AskodoxPosCatalogueScreen',
  'AskodoxPosDuesScreen',
  'AskodoxPosInvoicesScreen',
  'AskodoxPosInvoiceScreen',
  'AskodoxPosPrinterScreen',
  'AskodoxPosKitchenScreen',
  'AskodoxPosPurchaseScreen',
  'AskodoxPosPurchaseOrdersScreen',
  'AskodoxPosSelfShopScreen',
  'AskodoxPosSelfShopCheckScreen',
  'AskodoxSelfShopScreen',
  'AskodoxBizCashbookScreen',
  'AskodoxBizReportSettingsScreen',
  'AskodoxBizCheckInScreen',
  'AskodoxBizAttSetupScreen',
  // Stage 2, group 1 (bills).
  'AskodoxBillHistoryScreen',
  'AskodoxBizBillHistoryScreen',
  'AskodoxPosCollectScreen',
  'AskodoxBizDuesScreen',
  'AskodoxBizSectionScreen',
  'AskodoxDuesScreen',
  'AskodoxPosStockReportScreen',
  'AskodoxPosDayScreen',
  'AskodoxBizReportsScreen',
  'AskodoxDeskMenuScreen',
  'AskodoxBizMenuScreen',
  'AskodoxMenuItemRow',
  'AskodoxPosTablesScreen',
  'AskodoxPosOrderScreen',
  'AskodoxDeskSalesScreen',
  'AskodoxOrderDeskScreen',
  'AskodoxDeskOrdersScreen',
  'AskodoxQuickBillScreen',
  // Stage 2, group 4 (items).
  'AskodoxPosItemsScreen',
  'AskodoxPosItemDetailsScreen',
  // Stage 2, group 9a (bookings, monthly, jobs).
  'AskodoxBizBookingsScreen',
  'AskodoxBizJobsScreen',
  'AskodoxBizMonthlyScreen',
  // Stage 2, group 5b (suppliers).
  'AskodoxPosSuppliersScreen',
  'AskodoxPosSupplierScreen',
  // Stage 2, group 5a (customers + GST).
  'AskodoxPosCustomersScreen',
  'AskodoxPosCustomerScreen',
  'AskodoxPosGstScreen',
  'AskodoxPosCrmCustomerScreen',
  // Stage 2, group 6 (staff).
  'AskodoxPosStaffScreen',
  'AskodoxBizStaffPersonScreen',
  'AskodoxBizSalaryScreen',
  'AskodoxBizAttTodayScreen',
  // Stage 2, group 10 (CRM).
  'AskodoxPosCrmScreen',
  'AskodoxPosCrmLeadsScreen',
  'AskodoxPosCrmLeadScreen',
];

final _hook = RegExp(r"queryParameters\['full'\]|full=1|fullRoute|StepsFull'");

Iterable<File> _dartFiles() => Directory('lib')
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'));

String _rel(File f) => f.path.replaceAll(r'\', '/');

int _hooksIn(String source) {
  var n = 0;
  for (final line in source.split('\n')) {
    if (line.trim().startsWith('//')) continue;
    n += _hook.allMatches(line).length;
  }
  return n;
}

void main() {
  test('old-page hooks only shrink (stage 2 lowers the numbers)', () {
    final grown = <String>[];
    for (final f in _dartFiles()) {
      final path = _rel(f);
      final n = _hooksIn(f.readAsStringSync());
      final allowed = _allowedHooks[path] ?? 0;
      if (n > allowed) grown.add('$path: $n old-page hooks (allowed $allowed)');
    }
    expect(grown, isEmpty, reason: 'A removed old page (?full=1) came back. Build it into the 3-step page instead.');
  });

  test('stage-1 routes always open the 3-step page', () {
    final routes = [
      for (final f in _dartFiles())
        if (f.path.endsWith('_routes.dart') || f.path.endsWith('router.dart')) f.readAsStringSync(),
    ].join('\n');
    final wrong = <String>[];
    for (final path in _stage1Routes) {
      final at = routes.indexOf("path: '$path',");
      expect(at, isNot(-1), reason: 'route $path not found');
      var end = routes.indexOf('GoRoute(', at);
      if (end == -1) end = routes.length;
      if (routes.substring(at, end).contains("queryParameters['full']")) wrong.add(path);
    }
    expect(wrong, isEmpty);
  });

  test('the removed old classes stay removed', () {
    final back = <String>[];
    for (final f in _dartFiles()) {
      final source = f.readAsStringSync();
      for (final name in _removedClasses) {
        if (RegExp('class $name\\b').hasMatch(source)) back.add('${_rel(f)}: $name');
      }
    }
    expect(back, isEmpty);
  });
}
