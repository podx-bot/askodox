import '../../wrong_payment/wrong_payment_screen.dart';
import '../../camera_one/camera_one_screen.dart';
import '../../today_board/today_board_screen.dart';
import 'package:flutter/foundation.dart' show ValueKey;
import '../../../core/navigation/said_words.dart';
import '../../bargain/bargain.dart';
import '../../print/print_customer_screen.dart';
import '../../print/print_setup_screen.dart';
import '../../bargain/group_buy.dart';
import '../../returns/returns_screens.dart';
import '../../shop_cameras/shop_cameras_screen.dart';
import '../../desk_kiosk/desk_kiosk_screen.dart';
import '../../meeting/agents_meeting_screen.dart';
import '../../mentor/mentor_screen.dart';
import '../../paymail/paymail_screen.dart';
import '../data/pos_payment_alerts.dart' show askodoxBankMailOn;
import '../../../core/ui/ui_switches.dart' show askodoxOneSetupOn;
import '../../reel_machine/reel_machine_screen.dart';
import '../../skills/skills_screens.dart';
import 'package:go_router/go_router.dart';

import '../../camera_study/camera_study_screen.dart';
import '../../money_home/money_route_screens.dart';
import '../../money_home/pay_voice_first_screen.dart';
import '../../steps/presentation/account_steps_screens.dart';
import '../../steps/presentation/day_steps_screen.dart';
import '../../steps/presentation/bulk_price_steps_screen.dart';
import '../../steps/presentation/cart_steps_screen.dart';
import '../../steps/presentation/due_reminders_steps_screen.dart';
import '../../steps/presentation/listing_fill_steps_screen.dart';
import '../../steps/presentation/family_list_screen.dart';
import '../../steps/presentation/shop_link_steps_screen.dart';

import 'payment_notice_screen.dart';
import 'pos_advance_screens.dart';
import 'delivery_jobs_screens.dart';
import 'my_payment_alerts_screen.dart';
import 'money_screens.dart';
import 'my_phone_payments_screen.dart';
import 'payments_hub_screen.dart';
import 'pos_payment_alerts_screen.dart';
import '../../steps/presentation/collect_steps_screens.dart';
import '../../steps/presentation/crm_more_steps_screens.dart';
import '../../steps/presentation/crm_steps_screens.dart';
import '../../steps/presentation/desk_qr_steps_screens.dart';
import '../../steps/presentation/glance_steps_screens.dart';
import '../../steps/presentation/items_steps_screens.dart';
import '../../steps/presentation/desk_menu_steps_screens.dart';
import '../../steps/presentation/desk_settings_steps_screens.dart';
import '../../steps/presentation/agent_team_screens.dart';
import '../../steps/presentation/agents_steps_screens.dart';
import '../../steps/presentation/branches_steps_screen.dart';
import '../../steps/presentation/buyer_agent_steps_screen.dart';
import '../../steps/presentation/catalogue_steps_screen.dart';
import '../../steps/presentation/hire_steps_screen.dart';
import '../../steps/presentation/my_bills_steps_screen.dart';
import '../../steps/presentation/my_deliveries_steps_screen.dart';
import '../../steps/presentation/my_work_steps_screen.dart';
import '../../steps/presentation/payment_methods_steps_screen.dart';
import '../../steps/presentation/pos_staff_steps_screens.dart';
import '../../steps/presentation/printer_steps_screens.dart';
import '../../steps/presentation/purchase_steps_screen.dart';
import '../../steps/presentation/selfshop_steps_screens.dart';
import '../../steps/presentation/invoice_steps_screens.dart';
import '../../steps/presentation/item_details_steps_screen.dart';
import '../../steps/presentation/order_code_steps_screen.dart';
import '../../steps/presentation/order_desk_steps_screen.dart';
import '../../steps/presentation/order_steps_screens.dart';
import '../../steps/presentation/order_track_steps_screen.dart';
import '../../steps/presentation/people_steps_screens.dart';
import '../../steps/presentation/report_steps_screens.dart';
import '../../steps/presentation/shop_chooser_steps_screen.dart';
import '../../steps/presentation/table_order_steps_screen.dart';
import '../../automations/shop_automations_screen.dart';
import '../../morning_brief/morning_brief_screen.dart';
import '../../table_watch/table_watch_screen.dart';
import '../../table_watch/table_report_screen.dart';
import '../../camera_eyes/camera_eyes_screen.dart';
import '../../camera_jobs/camera_jobs_screen.dart';
import '../../camera_trial/camera_trial_screen.dart';
import '../../camera_work/camera_work_screen.dart';
import '../../camera_ai/camera_ai_screen.dart';
import '../../shop_plans/shop_plans_screen.dart';
import '../../yield/live_stock.dart';
import '../../yield/stock_setup.dart';
import '../../yield/unload_live.dart';
import '../../yield/rate_trend.dart';
import '../../yield/weekly_report.dart';
import '../../shop_ready/shop_ready_screen.dart';
import '../../yield/yield_screen.dart';
import 'pos_sale_screen.dart';
import 'pos_shop_tool_screen.dart';
import '../../../config/router/old_shop_pages.dart';

/// Universal POS routes (entry: My Business -> Shop billing).
/// Shown in Phase 1 too: a person's own UPI QR / bank, so people pay them directly.
final askodoxPaymentMethodRoutes = <GoRoute>[
  // The Payments tab (redesign 2026-11-13): today, the week, latest payments, QR / alerts / accounts.
  GoRoute(
      path: '/me/payments',
      // Its doors all have their own place (page audit 2026-12-26): the person's own money page opens instead.
      redirect: (context, state) => askodoxOneSetupOn ? '/money?owner=me&lock=1' : null,
      builder: (context, state) => AskodoxPaymentsHubScreen(mineOnly: state.uri.queryParameters['mine'] == '1')),
  // Bills (owner 2026-11-16): the customer's own bills from shops, and a shop's bill history.
  GoRoute(
      path: '/me/bills',
      builder: (context, state) =>
          const AskodoxMyBillsStepsScreen()),
  // Owner 2026-11-22: the Money screen of each side opens only its own money (?owner=me | <shop id>&lock=1).
  // Buy together (owner 2026-12-05): join a neighbours' group by code; ?code= fills the box.
  GoRoute(
      path: '/group-buy',
      builder: (context, state) => AskodoxGroupBuyScreen(code: state.uri.queryParameters['code'] ?? '')),
  // Returns at any hour (owner 2026-12-05): the customer's own returns; ?bill=<invoice id> opens that bill's form.
  GoRoute(
      path: '/me/returns',
      builder: (context, state) => AskodoxMyReturnsScreen(bill: state.uri.queryParameters['bill'])),
  GoRoute(
      path: '/money',
      builder: (context, state) => AskodoxMoneyScreen(
          owner: state.uri.queryParameters['owner'], lockOwner: state.uri.queryParameters['lock'] == '1')),
  GoRoute(
      path: '/bills/:id',
      builder: (context, state) => AskodoxBillHistoryStepsScreen(businessId: state.pathParameters['id']!)),
  // Owner 2026-11-22: pages a Home chat shortcut can open (they live on the Money screen).
  GoRoute(
      path: '/payment-voice',
      // One page for all payment voice settings of this phone (owner 2026-12-22); a shop's counter keeps its own.
      redirect: (context, state) =>
          askodoxOneSetupOn && (state.uri.queryParameters['shop'] ?? '').isEmpty ? '/me/payments/phone' : null,
      builder: (context, state) => AskodoxPaymentVoiceScreen(shop: state.uri.queryParameters['shop'])),
  // Owner 2026-12-11: one cart from many shops + safe pay, due reminders from a paper photo.
  GoRoute(path: '/cart', builder: (context, state) => const AskodoxCartStepsScreen()),
  // Owner 2026-12-28: money that went to a wrong number (docs/designs/four-videos/wrong_payment.md).
  GoRoute(
      path: '/me/wrong-payment',
      builder: (context, state) => AskodoxWrongPaymentScreen(
          rowId: state.uri.queryParameters['id'] ?? '', caseId: state.uri.queryParameters['case'] ?? '')),
  GoRoute(path: '/me/due-reminders', builder: (context, state) => const AskodoxDueRemindersScreen()),
  GoRoute(
      path: '/me/dues',
      builder: (context, state) => const AskodoxMyDuesRouteScreen()),
  // Owner 2026-12-13: right after sign-in, the payment voice is set up FIRST (one spoken step at a time), then `next`.
  GoRoute(
      path: '/me/payments/voice-start',
      builder: (context, state) => AskodoxPayVoiceFirstScreen(
          next: state.uri.queryParameters['next'] ?? '/', reason: state.uri.queryParameters['reason'] ?? 'first')),
  // Owner 2026-12-16: a tapped payment notification opens THAT notification.
  GoRoute(
      path: '/me/payments/notice',
      builder: (context, state) {
        final q = state.uri.queryParameters;
        return AskodoxPaymentNoticeScreen(
            key: ValueKey<String>('${q['id']}'), id: q['id'] ?? '', title: q['title'] ?? '', text: q['text'] ?? '', shop: q['shop'] ?? '');
      }),
  GoRoute(
      path: '/me/payments/phone',
      builder: (context, state) => AskodoxMyPhonePaymentsScreen(
          open: state.uri.queryParameters['open'] ?? '', shop: state.uri.queryParameters['shop'] ?? '')),
  // ASKODOX payment mail (owner 2026-12-08): bank alert mails straight to ASKODOX (screens 5-8).
  GoRoute(
      path: '/me/payments/mail',
      // Owner 2026-12-20: bank mails hidden (askodoxBankMailOn): an old link / push opens My phone payments.
      redirect: (context, state) => askodoxBankMailOn ? null : '/me/payments/phone',
      builder: (context, state) => AskodoxPayMailScreen(
          step: int.tryParse(state.uri.queryParameters['step'] ?? '') ?? 0, fake: state.uri.queryParameters['fake'] ?? '')),
  GoRoute(
      path: '/me/payment-methods',
      builder: (context, state) => const AskodoxPaymentMethodsStepsScreen()),
  // Payment sound alerts without the POS (owner 2026-11-10): the shop, its staff and who hears the sound.
  GoRoute(path: '/me/payment-alerts', builder: (context, state) => const AskodoxMyPaymentAlertsScreen()),
  GoRoute(
      path: '/me/payment-alerts/:id',
      builder: (context, state) => AskodoxPosPaymentAlertsScreen(businessId: state.pathParameters['id']!)),
  // Each part of the alert menu is its own page: status | who | staff | voice | bank | history.
  GoRoute(
      path: '/me/payment-alerts/:id/:view',
      builder: (context, state) =>
          AskodoxPosPaymentAlertsScreen(businessId: state.pathParameters['id']!, view: state.pathParameters['view']!)),
];

/// Front desk (owner 2026-11-15: receptionist / waiter flow brings users, so it is in Phase 1 too): the customer's
/// QR menu + receptionist + live order, and the shop's one orders desk / menu / QR.
final askodoxFrontDeskRoutes = <GoRoute>[
  GoRoute(
      path: '/order-desk',
      builder: (context, state) => AskodoxOrderDeskStepsScreen(
          code: state.uri.queryParameters['code'] ?? '',
          kind: state.uri.queryParameters['kind'] ?? '',
          cart: state.uri.queryParameters['cart'] ?? '')),
  // QR print (owner 2026-12-13): a customer's files to a shop's printer. `code` = the shop's order QR, `slug` = the
  // shop link's print page (askodox.com/s/<slug>/print opens here).
  GoRoute(
      path: '/order-desk/print',
      builder: (context, state) => AskodoxPrintOrderScreen(
          code: state.uri.queryParameters['code'] ?? '', slug: state.uri.queryParameters['slug'] ?? '')),
  GoRoute(
      path: '/order-desk/enter',
      builder: (context, state) =>
          const AskodoxOrderCodeStepsScreen()),
  GoRoute(
      path: '/order-desk/track/:oid',
      builder: (context, state) => AskodoxOrderTrackStepsScreen(orderId: state.pathParameters['oid']!)),
  // Owner 2026-11-18: order notifications sent before the fix point here ("Page not found").
  GoRoute(path: '/order/track/:oid', redirect: (context, state) => '/order-desk/track/${state.pathParameters['oid']}'),
  GoRoute(path: '/pos/:id/orders', redirect: (context, state) => '/desk/${state.pathParameters['id']}'),
  GoRoute(
      path: '/desk/:id',
      builder: (context, state) => AskodoxOrdersStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/desk/:id/menu',
      builder: (context, state) => AskodoxDeskMenuStepsScreen(
          businessId: state.pathParameters['id']!,
          startVideo: state.uri.queryParameters['video'] == '1',
          startPhoto: state.uri.queryParameters['photo'] == '1',
          startAdd: state.uri.queryParameters['add'] == '1',
          startSite: state.uri.queryParameters.containsKey('site') ? askodoxSaidHere(state.uri, 'site') : null)),
  GoRoute(
      path: '/desk/:id/settings',
      builder: (context, state) => AskodoxDeskSettingsStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/desk/:id/sales',
      builder: (context, state) => AskodoxSalesStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/desk/:id/qr',
      builder: (context, state) => AskodoxDeskQrStepsScreen(businessId: state.pathParameters['id']!)),
];

final askodoxPosRoutes = <GoRoute>[
  // /my-shop/<tool>: the shop is found for the person (owner 2026-11-19: any shop tool from the chat or a pin).
  GoRoute(path: '/my-shop/dues', builder: (context, state) => AskodoxShopToolScreen(tool: 'dues', query: state.uri.query)),
  GoRoute(path: '/my-shop/sale', builder: (context, state) => AskodoxShopToolScreen(tool: 'sale', query: state.uri.query)),
  GoRoute(path: '/my-shop/payment-alerts', builder: (context, state) => AskodoxShopToolScreen(tool: 'payment-alerts', query: state.uri.query)),
  GoRoute(path: '/my-shop/collect', builder: (context, state) => AskodoxShopToolScreen(tool: 'collect', query: state.uri.query)),
  GoRoute(path: '/my-shop/orders', builder: (context, state) => AskodoxShopToolScreen(tool: 'orders', query: state.uri.query)),
  GoRoute(path: '/my-shop/send', builder: (context, state) => AskodoxShopToolScreen(tool: 'send', query: state.uri.query)),
  GoRoute(path: '/my-shop/tables', builder: (context, state) => AskodoxShopToolScreen(tool: 'tables', query: state.uri.query)),
  GoRoute(path: '/my-shop/kitchen', builder: (context, state) => AskodoxShopToolScreen(tool: 'kitchen', query: state.uri.query)),
  GoRoute(path: '/my-shop/items', builder: (context, state) => AskodoxShopToolScreen(tool: 'items', query: state.uri.query)),
  GoRoute(path: '/my-shop/prices', builder: (context, state) => AskodoxShopToolScreen(tool: 'prices', query: state.uri.query)),
  GoRoute(path: '/my-shop/stock-in', builder: (context, state) => AskodoxShopToolScreen(tool: 'stock-in', query: state.uri.query)),
  GoRoute(path: '/my-shop/suppliers', builder: (context, state) => AskodoxShopToolScreen(tool: 'suppliers', query: state.uri.query)),
  GoRoute(path: '/my-shop/expiry', builder: (context, state) => AskodoxShopToolScreen(tool: 'expiry', query: state.uri.query)),
  GoRoute(path: '/my-shop/customers', builder: (context, state) => AskodoxShopToolScreen(tool: 'customers', query: state.uri.query)),
  GoRoute(path: '/my-shop/agents', builder: (context, state) => AskodoxShopToolScreen(tool: 'agents', query: state.uri.query)),
  GoRoute(path: '/my-shop/bills', builder: (context, state) => AskodoxShopToolScreen(tool: 'bills', query: state.uri.query)),
  GoRoute(path: '/my-shop/day', builder: (context, state) => AskodoxShopToolScreen(tool: 'day', query: state.uri.query)),
  GoRoute(path: '/my-shop/today', builder: (context, state) => AskodoxShopToolScreen(tool: 'today', query: state.uri.query)),
  GoRoute(path: '/my-shop/gst', builder: (context, state) => AskodoxShopToolScreen(tool: 'gst', query: state.uri.query)),
  GoRoute(path: '/my-shop/staff', builder: (context, state) => AskodoxShopToolScreen(tool: 'staff', query: state.uri.query)),
  GoRoute(path: '/my-shop/attendance', builder: (context, state) => AskodoxShopToolScreen(tool: 'attendance', query: state.uri.query)),
  GoRoute(path: '/my-shop/salary', builder: (context, state) => AskodoxShopToolScreen(tool: 'salary', query: state.uri.query)),
  GoRoute(path: '/my-shop/split', builder: (context, state) => AskodoxShopToolScreen(tool: 'split', query: state.uri.query)),
  GoRoute(path: '/my-shop/printer', builder: (context, state) => AskodoxShopToolScreen(tool: 'printer', query: state.uri.query)),
  GoRoute(path: '/my-shop/advance', builder: (context, state) => AskodoxShopToolScreen(tool: 'advance', query: state.uri.query)),
  GoRoute(path: '/my-shop/selfshop', builder: (context, state) => AskodoxShopToolScreen(tool: 'selfshop', query: state.uri.query)),
  // Owner 2026-12-04: a shop video sent in the chat -> the menu page reads that same video at once.
  GoRoute(
      path: '/catalog-video',
      builder: (context, state) =>
          const AskodoxShopToolScreen(tool: 'catalog-video', page: '/desk/<id>/menu', query: 'video=1')),
  // Owner 2026-12-04: "my website is this, put all its items" -> the menu page reads that website.
  GoRoute(
      path: '/catalog-site',
      builder: (context, state) => AskodoxShopToolScreen(
          tool: 'catalog-site',
          page: '/desk/<id>/menu',
          query: Uri(queryParameters: {'site': askodoxSaidHere(state.uri)}).query)),
  GoRoute(path: '/my-shop/deskphone', builder: (context, state) => AskodoxShopToolScreen(tool: 'deskphone', query: state.uri.query)),
  GoRoute(path: '/my-shop/camera', builder: (context, state) => AskodoxShopToolScreen(tool: 'camera', query: state.uri.query)),
  // Owner 2026-12-28: this phone's camera at once ("put it in the demo, we test it with my phone").
  GoRoute(path: '/my-shop/live-camera', builder: (context, state) => AskodoxShopToolScreen(tool: 'live-camera', query: state.uri.query)),
  GoRoute(path: '/my-shop/camera-eyes', builder: (context, state) => AskodoxShopToolScreen(tool: 'camera-eyes', query: state.uri.query)),
  GoRoute(path: '/my-shop/camera-trial', builder: (context, state) => AskodoxShopToolScreen(tool: 'camera-trial', query: state.uri.query)),
  GoRoute(path: '/my-shop/camera-jobs', builder: (context, state) => AskodoxShopToolScreen(tool: 'camera-jobs', query: state.uri.query)),
  GoRoute(path: '/my-shop/camera-work', builder: (context, state) => AskodoxShopToolScreen(tool: 'camera-work', query: state.uri.query)),
  GoRoute(path: '/my-shop/camera-ai', builder: (context, state) => AskodoxShopToolScreen(tool: 'camera-ai', query: state.uri.query)),
  GoRoute(path: '/my-shop/print', builder: (context, state) => AskodoxShopToolScreen(tool: 'print', query: state.uri.query)),
  GoRoute(path: '/my-shop/returns', builder: (context, state) => AskodoxShopToolScreen(tool: 'returns', query: state.uri.query)),
  GoRoute(path: '/my-shop/bargains', builder: (context, state) => AskodoxShopToolScreen(tool: 'bargains', query: state.uri.query)),
  GoRoute(path: '/my-shop/jobs', builder: (context, state) => AskodoxShopToolScreen(tool: 'jobs', query: state.uri.query)),
  GoRoute(path: '/my-shop/bookings', builder: (context, state) => AskodoxShopToolScreen(tool: 'bookings', query: state.uri.query)),
  GoRoute(path: '/my-shop/monthly', builder: (context, state) => AskodoxShopToolScreen(tool: 'monthly', query: state.uri.query)),
  // Every other page of the My Business side, by its own id (/my-shop/s.yield): what the chat opens when told to (owner 2026-12-31).
  GoRoute(path: '/my-shop/:tool', builder: (context, state) => AskodoxShopToolScreen(tool: state.pathParameters['tool'] ?? '', query: state.uri.query)),
  // Owner 2026-12-18: the old "which shop?" page and the old shop dashboard are gone; the shop side page has both
  // (the shop chooser on its card, every dashboard tile in a step group, the offline-bills card on top).
  GoRoute(path: '/pos', builder: (context, state) => const AskodoxOldShopPageHop(to: '/mode?seller=1')),
  GoRoute(
      path: '/pos/:id',
      builder: (context, state) => AskodoxOldShopPageHop(to: askodoxShopSideRoute(state.pathParameters['id']!))),
  GoRoute(
      path: '/pos/:id/collect',
      builder: (context, state) => AskodoxCollectStepsScreen(businessId: state.pathParameters['id']!)),
  // Delivery jobs for the shop's own people (owner plan 2026-11-24 step 1) + the person's own delivery work page.
  GoRoute(
      path: '/pos/:id/deliveries',
      builder: (context, state) => AskodoxDeliveryJobsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/me/deliveries',
      builder: (context, state) =>
          const AskodoxMyDeliveriesStepsScreen()),
  // Workers under an authority (owner plan 2026-11-24 steps 3-6): the worker, the authority's team, a customer.
  GoRoute(
      path: '/me/work',
      builder: (context, state) => const AskodoxMyWorkStepsScreen()),
  GoRoute(
      path: '/pos/:id/team',
      // Owner 2026-12-11 (tester advice 25): no old page. Orders, finding / asking workers, documents, postings and the
      // registration live in the 3-step page.
      builder: (context, state) => AskodoxTeamStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/me/branches',
      builder: (context, state) => const AskodoxBranchesStepsScreen()),
  GoRoute(
      path: '/hire',
      builder: (context, state) =>
          const AskodoxHireStepsScreen()),
  // The person's OWN ways to be paid (any app's / bank's UPI QR, bank account).
  GoRoute(
      path: '/pos/:id/payment-alerts',
      builder: (context, state) => AskodoxPosPaymentAlertsScreen(businessId: state.pathParameters['id']!)),
  // Role-based AI agents (shop dashboard tile) + the personal buyer agent (Profile -> Personal Finance).
  GoRoute(
      path: '/pos/:id/agents',
      builder: (context, state) => AskodoxAgentsStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/pos/:id/agents/inbox', builder: (context, state) => AskodoxAgentInboxScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/pos/:id/agents/log', builder: (context, state) => AskodoxAgentLogScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/pos/:id/agents/settings', builder: (context, state) => AskodoxAgentSettingsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/agents/:agent',
      builder: (context, state) => AskodoxAgentStepsScreen(businessId: state.pathParameters['id']!, agent: state.pathParameters['agent']!)),
  GoRoute(
      path: '/me/agent',
      builder: (context, state) =>
          const AskodoxBuyerAgentStepsScreen()),
  // Business CRM (My Business -> Business CRM; also a tile on the shop dashboard).
  GoRoute(
      path: '/crm',
      builder: (context, state) => AskodoxShopChooserStepsScreen(
              titleEn: 'Business CRM',
              titleTe: 'Business CRM',
              openRoute: (id) => '/pos/$id/crm',
              jumpIfOne: true)),
  GoRoute(
      path: '/pos/:id/crm',
      // The whole CRM is the 3-step page (owner 2026-12-11: no old page). ?tab= picks its view: today / followups (the
      // follow-up push), quotations, complaints, reports; anything else = the enquiries list.
      builder: (context, state) => AskodoxEnquiriesStepsScreen(
          businessId: state.pathParameters['id']!, view: state.uri.queryParameters['tab'] ?? '')),
  GoRoute(
      path: '/pos/:id/crm/leads',
      // The enquiries list; ?stage= filters it (a pipeline row, a stage link).
      builder: (context, state) => AskodoxEnquiriesStepsScreen(
          businessId: state.pathParameters['id']!, view: 'leads', stage: state.uri.queryParameters['stage'] ?? '')),
  GoRoute(
      path: '/pos/:id/crm/lead/:lid',
      builder: (context, state) =>
          AskodoxCrmLeadStepsScreen(businessId: state.pathParameters['id']!, leadId: state.pathParameters['lid']!)),
  GoRoute(
      path: '/pos/:id/crm/complaint/:cid',
      builder: (context, state) => AskodoxCrmComplaintStepsScreen(businessId: state.pathParameters['id']!, complaintId: state.pathParameters['cid']!)),
  GoRoute(
      path: '/pos/:id/crm/customer/:cid',
      builder: (context, state) =>
          AskodoxCrmCustomerStepsScreen(businessId: state.pathParameters['id']!, customerId: state.pathParameters['cid']!)),
  GoRoute(
      path: '/pos/:id/sale',
      builder: (context, state) => AskodoxPosSaleScreen(
          businessId: state.pathParameters['id']!,
          leadId: state.uri.queryParameters['lead'],
          customerId: state.uri.queryParameters['customer'],
          say: askodoxSaidHere(state.uri),
          ask: state.uri.queryParameters['ask'])),
  // Tester advice 25 (owner 2026-12-11): the 3-step items page only; one item's stock, units, prices, offer and where it
  // is sold are rows on its own page below.
  GoRoute(
      path: '/pos/:id/items',
      builder: (context, state) => AskodoxItemsStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/listing-fill',
      builder: (context, state) => AskodoxListingFillScreen(businessId: state.pathParameters['id']!)),
  // Owner 2027-01-01: ASKODOX fills the whole shop (items, rates, details), one yes.
  GoRoute(path: '/pos/:id/ready', builder: (context, state) => AskodoxShopReadyScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/catalogue',
      builder: (context, state) => AskodoxCatalogueStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/item/:pid',
      builder: (context, state) =>
          AskodoxItemDetailsStepsScreen(
              businessId: state.pathParameters['id']!, productId: state.pathParameters['pid']!, photo: state.uri.queryParameters['photo'] == '1')),
  GoRoute(
      path: '/pos/:id/returns',
      builder: (context, state) => AskodoxShopReturnsScreen(businessId: state.pathParameters['id']!)),
  // Price talk (owner 2026-12-05): buyers' price asks + the owner's rule said in words.
  GoRoute(
      path: '/pos/:id/bargains',
      builder: (context, state) => AskodoxShopBargainsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/dues',
      builder: (context, state) => AskodoxDuesRemindersStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/customers',
      builder: (context, state) => AskodoxCustomersStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/customers/:cid',
      builder: (context, state) =>
          AskodoxCustomerAccountStepsScreen(businessId: state.pathParameters['id']!, customerId: state.pathParameters['cid']!)),
  GoRoute(
      path: '/pos/:id/invoices',
      // One list of bills (page audit 2026-12-26): Bill history, now also by the customer's name and with what came back.
      redirect: (context, state) => askodoxOneSetupOn ? '/biz/${state.pathParameters['id']}/money/history' : null,
      builder: (context, state) => AskodoxInvoicesStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/invoice/:iid',
      builder: (context, state) => AskodoxInvoiceStepsScreen(
              businessId: state.pathParameters['id']!,
              invoiceId: state.pathParameters['iid']!,
              fresh: state.uri.queryParameters['fresh'] == '1')),
  // Owner 2026-11-22: the 3-step day close; its old page was removed 2026-12-11 (tester advice 25).
  GoRoute(
      path: '/pos/:id/day',
      builder: (context, state) => AskodoxDayStepsScreen(businessId: state.pathParameters['id']!)),
  // Owner 2026-11-22: the shop's one free public page askodox.com/s/<name> (3 steps; only the owner makes it).
  GoRoute(path: '/pos/:id/print', builder: (context, state) => AskodoxPrintSetupScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/pos/:id/link', builder: (context, state) => AskodoxShopLinkStepsScreen(businessId: state.pathParameters['id']!)),
  // Owner 2026-11-25 ("ఒక్క టచ్" leftovers): change many prices at once (3 steps), and the family shopping list.
  GoRoute(
      path: '/pos/:id/automations',
      builder: (context, state) => AskodoxShopAutomationsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/pos/:id/prices', builder: (context, state) => AskodoxBulkPriceStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/me/family-list', builder: (context, state) => const AskodoxFamilyListScreen()),
  // Owner 2026-11-27: the morning brief -- three things for today, the person's own or one shop's.
  GoRoute(path: '/brief', builder: (context, state) => const AskodoxMorningBriefScreen()),
  // Owner 2026-12-04: Agents Meeting -- my agents / the shop's agents report and ask one yes / no each.
  GoRoute(path: '/meeting', builder: (context, state) => const AskodoxAgentsMeetingScreen()),
  // Owner 2026-12-07: Reel Machine -- reels made on a schedule, out only after the person's yes.
  GoRoute(
      path: '/reels/auto',
      builder: (context, state) => AskodoxReelMachineScreen(
          say: askodoxSaidHere(state.uri),
          draftId: state.uri.queryParameters['draft'] ?? '',
          businessId: state.uri.queryParameters['shop'] ?? '')),
  // Owner 2026-12-07: ASKODOX Mentor -- advice from the person's real facts + ONE ready setup (yes / no / stop).
  GoRoute(
      path: '/mentor',
      builder: (context, state) => AskodoxMentorScreen(
          say: askodoxSaidHere(state.uri),
          topic: state.uri.queryParameters['topic'] ?? '',
          from: state.uri.queryParameters['from'] ?? '')),
  GoRoute(
      path: '/pos/:id/mentor',
      builder: (context, state) => AskodoxMentorScreen(
          businessId: state.pathParameters['id']!,
          say: askodoxSaidHere(state.uri),
          topic: state.uri.queryParameters['topic'] ?? '',
          from: state.uri.queryParameters['from'] ?? '')),
  // Owner 2026-12-04: Skill Engine -- the skills ASKODOX made for me, and one skill's yes / no / stop preview.
  GoRoute(path: '/skills', builder: (context, state) => const AskodoxMySkillsScreen()),
  GoRoute(path: '/skills/:id', builder: (context, state) => AskodoxSkillScreen(skillId: state.pathParameters['id']!)),
  GoRoute(path: '/pos/:id/meeting', builder: (context, state) => AskodoxAgentsMeetingScreen(businessId: state.pathParameters['id']!)),
  // Owner 2026-12-19 ("అన్నీ ఇప్పుడే పెట్టు"): the today board -- shop time, today's numbers, month target, savings jar,
  // attendance garden.
  GoRoute(
      path: '/pos/:id/today',
      builder: (context, state) => AskodoxTodayBoardScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/brief',
      builder: (context, state) => AskodoxMorningBriefScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/gst',
      builder: (context, state) => AskodoxGstStepsScreen(businessId: state.pathParameters['id']!)),
  // The shop's people: names, roles and what each may open live in the 3-step page (old page removed 2026-12-11).
  GoRoute(
      path: '/pos/:id/staff',
      builder: (context, state) => AskodoxPosStaffStepsScreen(
          businessId: state.pathParameters['id']!, startAdd: state.uri.queryParameters['add'] == '1')),
  // Owner 2026-11-27 (phase 6): buy in one form, sell in another -- the real cost of a kg, profit, day stock.
  GoRoute(path: '/weekly', builder: (context, state) => const AskodoxWeeklyReportScreen()),
  GoRoute(path: '/trend', builder: (context, state) => const AskodoxRateTrendScreen()),
  GoRoute(path: '/pos/:id/stock-setup', builder: (context, state) => AskodoxStockSetupScreen(businessId: state.pathParameters['id']!)),
  // Owner 2026-12-04: ASKODOX Desk on the entrance phone / tablet (orders, owner UPI QR, token, owner PIN lock).
  GoRoute(path: '/pos/:id/desk-phone', builder: (context, state) => AskodoxDeskKioskScreen(businessId: state.pathParameters['id']!)),
  // Owner 2026-12-25: ONE camera page (look and report, this camera must do this, the moments).
  GoRoute(path: '/pos/:id/camera', builder: (context, state) => AskodoxCameraOneScreen(businessId: state.pathParameters['id']!, want: state.uri.queryParameters['job'] ?? '')),
  GoRoute(path: '/pos/:id/cameras', builder: (context, state) => AskodoxShopCamerasScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/camera-eyes',
      builder: (context, state) => AskodoxCameraEyesScreen(
          businessId: state.pathParameters['id']!,
          card: state.uri.queryParameters['card'] ?? '',
          on: state.uri.queryParameters['on'] ?? '',
          job: state.uri.queryParameters['job'] ?? '')),
  // Owner 2026-12-18: the camera trial (2-3 day look with the shop's yes, report, estimate, setup plan).
  GoRoute(
      path: '/pos/:id/camera-trial',
      builder: (context, state) => AskodoxCameraTrialScreen(businessId: state.pathParameters['id']!)),
  // Owner 2026-12-18: camera jobs -- each person's camera work comes to their own phone.
  GoRoute(
      path: '/pos/:id/camera-jobs',
      builder: (context, state) => AskodoxCameraJobsScreen(businessId: state.pathParameters['id']!)),
  // Owner 2026-12-16: the person's own phone records the unloading while the trips are counted; saved on that phone.
  GoRoute(
      path: '/pos/:id/unload-live',
      builder: (context, state) => AskodoxUnloadLiveScreen(
          businessId: state.pathParameters['id']!,
          item: state.uri.queryParameters['item'] ?? '',
          // owner 2026-12-20: opened from camera eyes it is ANY video (no weight pad until it is unloading)
          look: state.uri.queryParameters['look'] == '1' || !state.uri.queryParameters.containsKey('item'),
          say: askodoxSaidHere(state.uri))),
  GoRoute(
      path: '/pos/:id/camera-work',
      builder: (context, state) => AskodoxCameraWorkScreen(
          businessId: state.pathParameters['id']!,
          showLog: state.uri.queryParameters['log'] == '1',
          fromChat: state.uri.queryParameters['video'] == '1')),
  // Owner 2026-12-11: camera + on-phone AI jobs (gate count, ripe / raw, road, home, birth, exercise).
  GoRoute(
      path: '/pos/:id/camera-ai',
      builder: (context, state) =>
          AskodoxCameraAiScreen(businessId: state.pathParameters['id']!, job: state.uri.queryParameters['job'] ?? '')),
  GoRoute(path: '/pos/:id/camera-study', builder: (context, state) => AskodoxCameraStudyScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/pos/:id/live-stock', builder: (context, state) => AskodoxLiveStockScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/pos/:id/plans', builder: (context, state) => AskodoxShopPlansScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/my-shop/plans', builder: (context, state) => const AskodoxShopToolScreen(tool: 'plans', page: '/pos/<id>/plans')),
  GoRoute(path: '/pos/:id/yield', builder: (context, state) => AskodoxYieldScreen(businessId: state.pathParameters['id']!)),
  // Owner 2026-11-27 (phase 5): table watch -- who is sitting, for how long, from the table QR (no camera).
  GoRoute(
      path: '/pos/:id/tables/watch',
      builder: (context, state) => AskodoxTableWatchScreen(businessId: state.pathParameters['id']!)),
  // Owner 2026-12-09: the day's table report (turns, sitting / cleaning minutes, busiest hour, waiting list).
  GoRoute(
      path: '/pos/:id/tables/report',
      builder: (context, state) => AskodoxTableReportScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/tables',
      builder: (context, state) => AskodoxTablesStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/order/:oid',
      builder: (context, state) =>
          AskodoxTableOrderStepsScreen(businessId: state.pathParameters['id']!, orderId: state.pathParameters['oid']!)),
  GoRoute(
      path: '/pos/:id/kitchen',
      builder: (context, state) => AskodoxKitchenStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/suppliers',
      builder: (context, state) => AskodoxSuppliersStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/suppliers/:sid',
      builder: (context, state) =>
          AskodoxSupplierAccountStepsScreen(businessId: state.pathParameters['id']!, supplierId: state.pathParameters['sid']!)),
  GoRoute(
      path: '/pos/:id/purchase/new',
      builder: (context, state) => AskodoxPurchaseStepsScreen(
          businessId: state.pathParameters['id']!, eyes: state.uri.queryParameters['eyes'] ?? '')),
  GoRoute(
      path: '/pos/:id/purchase-orders',
      builder: (context, state) => AskodoxPurchaseOrdersStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/stock-report',
      builder: (context, state) => AskodoxStockStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/printer',
      builder: (context, state) => AskodoxPrinterStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/advance', builder: (context, state) => AskodoxPosAdvanceSettingsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/selfshop',
      builder: (context, state) => AskodoxSelfShopOwnerStepsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/pos/:id/selfshop/:sid',
      builder: (context, state) => AskodoxSelfShopCheckStepsScreen(businessId: state.pathParameters['id']!, sessionId: state.pathParameters['sid']!)),
  // Customer side: scan & shop in a store that turned self-shopping on.
  GoRoute(
      path: '/shop-scan',
      builder: (context, state) =>
          const AskodoxShopScanStepsScreen()),
  // Customer side: approve / reject what shops recorded against your number.
  GoRoute(path: '/me/shop-advances', builder: (context, state) => const AskodoxMyShopAdvancesScreen()),
];
