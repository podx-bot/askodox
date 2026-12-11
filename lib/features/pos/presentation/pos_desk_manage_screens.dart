// Order steps who hears each ring (desk settings) and the staff roles. The old sales page that lived here was removed
// 2026-12-11 (stage 2 of tester advice 25): `/desk/:id/sales` is the 3-step sales page.

const askodoxDeskSteps = <(String, String, String)>[
  ('new', 'New order → who is told', 'కొత్త ఆర్డర్ → ఎవరికి'),
  ('kitchen', 'Kitchen (after accepted)', 'వంటగది (అంగీకరించాక)'),
  ('ready', 'Ready to serve / pick up', 'సిద్ధం (వడ్డించడం / ఇవ్వడం)'),
  ('delivery', 'Ready for delivery', 'డెలివరీకి సిద్ధం'),
];

const askodoxDeskStaffRoles = ['manager', 'cashier', 'kitchen', 'waiter', 'delivery'];
