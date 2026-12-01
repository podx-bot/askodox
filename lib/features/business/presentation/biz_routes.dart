import 'package:go_router/go_router.dart';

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
import 'biz_hub.dart';
import 'biz_menu.dart';
import 'biz_money.dart';
import 'biz_reports.dart';
import 'biz_staff.dart';
import 'biz_work.dart';
import '../../followups/followups_screens.dart';
import '../../hospital/hospital_screens.dart';
import '../../memberships/memberships_screens.dart';
import '../../school/school_screens.dart';
import '../../seats/seats_screens.dart';

/// The business hub's pages (owner 2026-11-18): `/biz/:id` is the hub, `/biz/:id/:group` a group page.
final askodoxBizRoutes = <GoRoute>[
  GoRoute(path: '/biz/:id', builder: (c, s) => AskodoxBizHubScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/menu',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizMenuScreen(businessId: s.pathParameters['id']!)
          : AskodoxBizMenuStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(path: '/biz/:id/menu/sort', builder: (c, s) => AskodoxBizMenuSortScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/menu/section/:name',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizSectionScreen(businessId: s.pathParameters['id']!, section: s.pathParameters['name']!)
          : AskodoxBizSectionStepsScreen(businessId: s.pathParameters['id']!, section: s.pathParameters['name']!)),
  GoRoute(
      path: '/biz/:id/menu/item/:pid',
      builder: (c, s) => AskodoxBizItemScreen(businessId: s.pathParameters['id']!, productId: s.pathParameters['pid']!)),
  GoRoute(
      path: '/biz/:id/money/cashbook',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizCashbookScreen(businessId: s.pathParameters['id']!)
          : AskodoxCashbookStepsScreen(businessId: s.pathParameters['id']!)),
  // Owner 2026-11-22: dues and check-in are 3-step pages; the old pages stay at ?full=1 (their "⋮").
  GoRoute(
      path: '/biz/:id/money/dues',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizDuesScreen(businessId: s.pathParameters['id']!)
          : AskodoxDuesStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/money/history',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizBillHistoryScreen(businessId: s.pathParameters['id']!)
          : AskodoxBillHistoryStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/reports',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizReportsScreen(businessId: s.pathParameters['id']!)
          : AskodoxReportsStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/reports/day',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizReportsScreen(businessId: s.pathParameters['id']!, date: s.uri.queryParameters['date'] ?? '')
          : AskodoxReportsStepsScreen(businessId: s.pathParameters['id']!, date: s.uri.queryParameters['date'] ?? '')),
  GoRoute(
      path: '/biz/:id/reports/settings',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizReportSettingsScreen(businessId: s.pathParameters['id']!)
          : AskodoxReportSettingsStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(path: '/biz/:id/staff', builder: (c, s) => AskodoxBizStaffScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/staff/today',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizAttTodayScreen(businessId: s.pathParameters['id']!)
          : AskodoxAttendanceStepsScreen(businessId: s.pathParameters['id']!, said: s.uri.queryParameters['say'] ?? '')),
  GoRoute(
      path: '/biz/:id/staff/checkin',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizCheckInScreen(businessId: s.pathParameters['id']!)
          : AskodoxCheckInStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(path: '/biz/:id/staff/kiosk', builder: (c, s) => AskodoxBizKioskScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/staff/person/:ref',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizStaffPersonScreen(businessId: s.pathParameters['id']!, staffRef: s.pathParameters['ref']!)
          : AskodoxStaffPersonStepsScreen(businessId: s.pathParameters['id']!, staffRef: s.pathParameters['ref']!)),
  GoRoute(
      path: '/biz/:id/staff/salary',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizSalaryScreen(businessId: s.pathParameters['id']!)
          : AskodoxSalaryStepsScreen(businessId: s.pathParameters['id']!)),
  // Canvas "Order" (owner 2026-11-29): a spoken order split into tasks for the people who usually do each part.
  GoRoute(
      path: '/biz/:id/staff/split',
      builder: (c, s) => AskodoxOrderSplitScreen(businessId: s.pathParameters['id']!, said: s.uri.queryParameters['say'] ?? '')),
  GoRoute(path: '/biz/:id/staff/tasks', builder: (c, s) => AskodoxBizTasksScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/staff/setup',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizAttSetupScreen(businessId: s.pathParameters['id']!)
          : AskodoxAttSetupStepsScreen(businessId: s.pathParameters['id']!)),
  // Business Kit ways 3-5 (owner 2026-11-24): before the group catch-all below.
  // Owner 2026-11-24: the 3-step versions; the old pages stay at ?full=1 (header ⋮).
  GoRoute(path: '/biz/:id/seats', builder: (c, s) => AskodoxSeatsOwnerScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/seats/:show',
      builder: (c, s) => AskodoxSeatShowScreen(businessId: s.pathParameters['id']!, showId: s.pathParameters['show']!)),
  GoRoute(
      path: '/biz/:id/bookings',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizBookingsScreen(businessId: s.pathParameters['id']!)
          : AskodoxBookingStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/jobs',
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizJobsScreen(businessId: s.pathParameters['id']!)
          : AskodoxJobStepsScreen(businessId: s.pathParameters['id']!)),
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
      builder: (c, s) => s.uri.queryParameters['full'] == '1'
          ? AskodoxBizMonthlyScreen(businessId: s.pathParameters['id']!)
          : AskodoxMonthlyStepsScreen(businessId: s.pathParameters['id']!)),
  GoRoute(
      path: '/biz/:id/:group',
      builder: (c, s) => AskodoxBizGroupScreen(businessId: s.pathParameters['id']!, groupId: s.pathParameters['group']!)),
];
