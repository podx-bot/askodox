import 'package:flutter/material.dart';


/// Role-based AI agents of a shop (backend `pos_agents.py`). An agent is offered only when
/// the person's POS role has its permission; its answer comes from the shop's records (the
/// AI only re-words them); sensitive actions are PROPOSED and run only after an owner /
/// manager approves.

IconData askodoxAgentIcon(String id) => switch (id) {
      'owner' => Icons.workspace_premium_outlined,
      'sales' => Icons.trending_up,
      'support' => Icons.support_agent,
      'finance' => Icons.account_balance_wallet_outlined,
      'inventory' => Icons.inventory_2_outlined,
      'hr' => Icons.badge_outlined,
      'tax' => Icons.receipt_long_outlined,
      _ => Icons.smart_toy_outlined,
    };

