

/// One-tap pay dates: tomorrow, 3 days, 1 week, end of this month (or next month when it is near).
List<(String, String, DateTime)> askodoxDueDateChoices(DateTime today) {
  final day = DateTime(today.year, today.month, today.day);
  var monthEnd = DateTime(day.year, day.month + 1, 0);
  if (monthEnd.difference(day).inDays < 3) monthEnd = DateTime(day.year, day.month + 2, 0);
  return [
    ('Tomorrow', 'రేపు', day.add(const Duration(days: 1))),
    ('3 days', '3 రోజులు', day.add(const Duration(days: 3))),
    ('1 week', '1 వారం', day.add(const Duration(days: 7))),
    ('Month end', 'నెలాఖరు', monthEnd),
  ];
}

String askodoxIsoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

