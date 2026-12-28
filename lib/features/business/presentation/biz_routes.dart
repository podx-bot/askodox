import 'package:go_router/go_router.dart';
import '../../../core/navigation/said_words.dart';

import '../../steps/presentation/att_setup_steps_screens.dart';
import '../../steps/presentation/biz_menu_steps_screens.dart';
import '../../steps/presentation/checkin_steps_screen.dart';
import '../../steps/presentation/glance_steps_screens.dart';
import '../../steps/presentation/order_split_screen.dart';
import '../../steps/presentation/person_steps_screens.dart';
import '../../steps/presentation/report_steps_screens.dart';
import '../../steps/presentation/staff_steps_screens.dart';
import '../../steps/presentation/work_steps_screens.dart';
import '../../steps/presentation/dues_steps_screen.dart';
import '../../service_orders/service_steps_screens.dart';
import '../../service_orders/shop_extras_screens.dart';
import 'biz_menu.dart';
import 'biz_staff.dart';
import '../../followups/followups_screens.dart';
import '../../hospital/hospital_screens.dart';
import '../../memberships/memberships_screens.dart';
import '../../school/school_screens.dart';
import '../../seats/seats_screens.dart';
import '../../seats/ticket_steps_screens.dart';
import '../../people_market/rx_screens.dart' show AskodoxShopRxScreen;
import '../../../config/router/old_shop_pages.dart';
import '../../../core/ui/ui_switches.dart' show askodoxOneSetupOn;

/// The business pages. The old hub (`/biz/:id`) and its group pages (`/biz/:id/:group`) are gone (owner 2026-12-18):
/// an old link to them lands on the shop side page, where the step groups do their jobs.
final askodoxBizRoutes = <GoRoute>[
  GoRoute(path: '/biz/:id', builder: (c, s) => AskodoxOldShopPageHop(to: askodoxShopSideRoute(s.pathParameters['id']!))),
  GoRoute(
      path: '/biz/:id/menu',
      builder: (c, s) => AskodoxBizMenuStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(path: '/biz/:id/menu/sort', builder: (c, s) => AskodoxBizMenuSortScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/menu/section/:name',
      builder: (c, s) => AskodoxBizSectionStepsScreen(businessId: s.pathParameters['id']!, section: s.pathParameters['name']!)),
  GoRoute(
      path: '/biz/:id/menu/item/:pid',
      builder: (c, s) => AskodoxBizItemScreen(businessId: s.pathParameters['id']!, productId: s.pathParameters['pid']!)),
  GoRoute(
      path: '/biz/:id/money/cashbook',
      builder: (c, s) => AskodoxCashbookStepsScreen(businessId: s.pathParameters['id']!)),
  // Owner 2026-11-22: dues and check-in are 3-step pages; their old pages were removed 2026-12-11 (tester advice 25).
  GoRoute(
      path: '/biz/:id/money/dues',
      builder: (c, s) => AskodoxDuesStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/money/history',
      builder: (c, s) => AskodoxBillHistoryStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/reports',
      builder: (c, s) => AskodoxReportsStepsScreen(businessId: s.pathParameters['id']!)),
  // The night report push opens one day; the old report page was removed 2026-12-11 (tester advice 25).
  GoRoute(
      path: '/biz/:id/reports/day',
      builder: (c, s) => AskodoxReportsStepsScreen(businessId: s.pathParameters['id']!, date: s.uri.queryParameters['date'] ?? '')),
  GoRoute(
      path: '/biz/:id/reports/settings',
      builder: (c, s) => AskodoxReportSettingsStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/staff',
      // Page audit 2026-12-26: the same counts and people are on Today's attendance; every other tile has its own button.
      redirect: (c, s) => askodoxOneSetupOn && s.uri.path == '/biz/${s.pathParameters['id']}/staff' ? '/biz/${s.pathParameters['id']}/staff/today' : null,
      builder: (c, s) => AskodoxBizStaffScreen(businessId: s.pathParameters['id']!)),
  // Staff pages are 3-step pages; their old pages were removed 2026-12-11 (tester advice 25): markers, salary settings,
  // salary lines and "given" for any person live in them.
  GoRoute(
      path: '/biz/:id/staff/today',
      builder: (c, s) => AskodoxAttendanceStepsScreen(businessId: s.pathParameters['id']!, said: askodoxSaidHere(s.uri))),
  GoRoute(
      path: '/biz/:id/staff/checkin',
      builder: (c, s) => AskodoxCheckInStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(path: '/biz/:id/staff/kiosk', builder: (c, s) => AskodoxBizKioskScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/staff/person/:ref',
      builder: (c, s) => AskodoxStaffPersonStepsScreen(businessId: s.pathParameters['id']!, staffRef: s.pathParameters['ref']!)),
  GoRoute(
      path: '/biz/:id/staff/salary',
      builder: (c, s) => AskodoxSalaryStepsScreen(businessId: s.pathParameters['id']!)),
  // Canvas "Order" (owner 2026-11-29): a spoken order split into tasks for the people who usually do each part.
  GoRoute(
      path: '/biz/:id/staff/split',
      builder: (c, s) => AskodoxOrderSplitScreen(businessId: s.pathParameters['id']!, said: askodoxSaidHere(s.uri))),
  GoRoute(path: '/biz/:id/staff/tasks', builder: (c, s) => AskodoxBizTasksScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/staff/setup',
      builder: (c, s) => AskodoxAttSetupStepsScreen(businessId: s.pathParameters['id']!)),
  // Business Kit ways 3-5 (owner 2026-11-24): before the group catch-all below. The 3-step pages; their old pages were
  // removed 2026-12-11 (tester advice 25): new bookings, bookable things, plans, members, job details live in them.
  GoRoute(path: '/biz/:id/seats', builder: (c, s) => AskodoxSeatsOwnerScreen(businessId: s.pathParameters['id']!)),
  // Owner 2026-12-11: before `/biz/:id/seats/:show`, or "gate" / "repeat" would be read as a show id.
  GoRoute(path: '/biz/:id/seats/gate', builder: (c, s) => AskodoxGateCheckStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/seats/repeat', builder: (c, s) => AskodoxRepeatShowsStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/seats/:show',
      builder: (c, s) => AskodoxSeatShowScreen(businessId: s.pathParameters['id']!, showId: s.pathParameters['show']!)),
  GoRoute(
      path: '/biz/:id/bookings',
      builder: (c, s) => AskodoxBookingStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/jobs',
      builder: (c, s) => AskodoxJobStepsScreen(businessId: s.pathParameters['id']!)),
  // Marketplace wave 2 (owner 2026-12-11): a service job (pickup -> work -> drop), size charts, old-item exchange.
  GoRoute(
      path: '/biz/:id/jobs/:job',
      builder: (c, s) => AskodoxShopServiceJobScreen(businessId: s.pathParameters['id']!, jobId: s.pathParameters['job']!)),
  GoRoute(path: '/biz/:id/size-charts', builder: (c, s) => AskodoxSizeChartsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(path: '/biz/:id/exchange', builder: (c, s) => AskodoxShopExchangeScreen(businessId: s.pathParameters['id']!)),
  // Owner 2026-11-27 (phase 3): term members + attendance for every business that sells time by the term.
  GoRoute(path: '/biz/:id/members', builder: (c, s) => AskodoxMembersScreen(businessId: s.pathParameters['id']!)),
  // Owner 2026-12-01: follow-up plans after a sale / treatment, for every business.
  // Owner 2026-12-01: Hospital Kit (way 9) -- OP desk, entrance tab, doctor's token page, pharmacy.
  GoRoute(path: '/biz/:id/op', builder: (c, s) => AskodoxOpDeskScreen(businessId: s.pathParameters['id']!)),
  GoRoute(path: '/biz/:id/op/kiosk', builder: (c, s) => AskodoxHospitalOpScreen(businessId: s.pathParameters['id']!, desk: true)),
  GoRoute(
      path: '/biz/:id/op/token/:token',
      builder: (c, s) => AskodoxDoctorTokenScreen(businessId: s.pathParameters['id']!, tokenId: s.pathParameters['token']!)),
  GoRoute(path: '/biz/:id/pharmacy', builder: (c, s) => AskodoxPharmacyScreen(businessId: s.pathParameters['id']!)),
  // Marketplace wave 2B (owner 2026-12-11): prescription photos from buyers nearby; the pharmacist answers.
  GoRoute(path: '/biz/:id/rx', builder: (c, s) => AskodoxShopRxScreen(businessId: s.pathParameters['id']!)),
  GoRoute(path: '/biz/:id/follow-ups', builder: (c, s) => AskodoxFollowUpBoardScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/members/attendance',
      builder: (c, s) => AskodoxMembersAttendanceScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/members/report',
      builder: (c, s) => AskodoxMembersReportScreen(businessId: s.pathParameters['id']!)),
  // Owner 2026-11-28: classes + daily register + gate + health room for a school / tuition / college.
  GoRoute(path: '/biz/:id/school', builder: (c, s) => AskodoxSchoolScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/monthly',
      builder: (c, s) => AskodoxMonthlyStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/:group',
      builder: (c, s) => AskodoxOldShopPageHop(to: askodoxShopSideRoute(s.pathParameters['id']!))),
];
