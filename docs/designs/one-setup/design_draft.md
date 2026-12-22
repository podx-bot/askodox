# ONE SETUP: every page has exactly one home (owner 2026-12-22, "Yes")

Canvas: https://claude.ai/artifact/A58YUxuN1vKDRwdB5E7W5f, page "కొత్త డిజైన్".

## 0. Owner's words (summary)
The ☰ is cluttered. The నేను / నా బిజినెస్ icon grids repeat what the menu has. Put the 7 agents where Claude's app shows
the model name in the chat box. Never the same feature in two places ("ఒకేసారి 2 ఎందుకు"). The user must still learn what
exists: by seeing it under the agent, and by ASKODOX saying it in normal chat.

## 1. The rule
| Place | Question it answers | Holds |
|---|---|---|
| ☰ | who am I, what did I say before | Me / My Business, shop chooser + new shop, old chats (search, star, saved), new chat, Settings button, sign in |
| Agent button in the Home chat box | what work do I need | ఆటో + 7 agents of the side; an agent shows every page it has |
| Settings | set once and leave | my details, shop setup pages, language, theme, help modes, location, payment voice, notifications, phone health, glasses, AI credits, ideas, partner, account + privacy, about, help, logout |

## 2. Switch
`askodoxOneSetupOn` in `lib/core/ui/ui_switches.dart`: false by default (older widget tests keep the old menu + grids), true in
`askodoxApplyOwnerUi()`. Off = today's app exactly. No old code is deleted in this PR (removal = later PR after the phone test).

## 3. Data: `lib/features/agents/agent_pages.dart` (pure)
- `askodoxAgentsFor(seller)`: ordered list of agents (id, te, en, icon, short line te / en). Seller: shop, money, orders, people,
  camera, marketing, manager. Buyer: me instead of shop. Ids = the server groups (`chat_actions.AGENT_GROUPS`).
- `askodoxAgentSections`: per side + agent, sections (title te / en, page ids in order). `askodoxSetupPageIds`: pages whose
  home is Settings: s.details s.printer s.selfshop s.plans s.voice s.alerts s.attsetup s.reportset; b.voice b.apps b.language.
- The pages themselves come from `askodoxBuyerPages` / `askodoxSellerPages(id, business)`: role ticks, kit flows and food rules
  stay there, so a page the person may not see never shows. A section with no page left is not drawn.
- Extra pages that lived only on the grid cards / the old ☰: `/money?owner=me|<shop>&lock=1` (money), `/notices/new[?shop=]`
  (marketing, seller), `/services/shop` (orders, seller, only `askodoxHasRechargeWorkProvider`).
- Guard test: every shipped page id sits in exactly one section or in the setup set, both sides.

## 4. Agent button: `lib/features/agents/agent_picker.dart`
- `askodoxAgentProvider` StateProvider<String> 'auto'. Not saved: the app opens on ఆటో. Changing side or shop = 'auto'.
- `AskodoxAgentPill` sits in a row ABOVE the words? No: `AskodoxChatBar` gets an optional `agent` widget. With it the bar is two
  rows like Claude's: words on top; + · pill · (space) · eye · mic · Talk/Send below. Without it (19 other bars) nothing changes.
  Recording row unchanged.
- Tap = bottom sheet: ఆటో + 7 agents (name + short line). Tap an agent = the sheet shows that agent's pages (sections of
  chips), the pill shows its name. ఆటో = closes.
- An empty Home chat with an agent chosen shows the same sections under the greeting instead of "ఇవి అడగొచ్చు".
- The pill NEVER limits the chat: nothing is sent to the server; a staff question while డబ్బు is chosen is routed by the AI as
  always (rule ai-decides-actions). It only decides what the person SEES.
- Seller with no shop: the panel is `AskodoxShopSetupCard`. Seller signed out: sign-in button. Loading / error: progress / retry.
- `AskodoxPosQueueCard` (offline bills) shows on the empty Home chat on the business side.

## 5. ☰: `lib/shared/widgets/one_menu.dart`
Full-height panel. `AskodoxMenuBox.build` returns it when the switch is on (dialog on phones, docked on tablets with `onPick`).
Keys kept: askodoxMenuBox / askodoxMenuDocked, askodoxMenuSide-buy / -sell, askodoxMenu-newchat, askodoxMenu-settings,
askodoxMenuRecent-<i>, askodoxMenu-saved, askodoxMenu-signin. Settings value opens `/me/setup`.

## 6. Settings: `lib/features/settings/one_settings_screen.dart`, route `/me/setup`
Rows only LINK to pages that exist, plus the theme row and the help switch. Bottom row: Logout (shared sign-out flow).
"ఖాతా & ప్రైవసీ" opens the present `/profile?view=settings` (memory, privacy, delete account, tests, staff workspace, version).
Shop rows: only what this person's role shows.

## 7. Old addresses
With the switch on `/mode` and `/money-home` build `AskodoxOneSetupHop`: `?shop=` / `?seller=1` choose the side + shop, then
`go('/')` with agent shop / money chosen. Pushes, chat cards and old links therefore still land somewhere useful.
`money_tour` is not started on the hop.

## 8. Words that must follow
`app_facts.py` (pin_page, buy_sell, recharge, delete_account, language), `kit_pages.py` way-there line, `test_runs.py` steps with
"మూడు గీతల మెనూ", `screen_help.dart` `/mode` `/money-home` + new `/me/setup`, guide home tour text.

## 9. ASKODOX tells what exists, in chat
One MEANING rule in the advice + routing prompts: when what the person says is work ASKODOX already does, say so in one line, do or offer
it (అవును / సరిచెయ్యి / కాదు); ONE feature a reply, only when it fits, never repeated after a కాదు in this chat, never an advert.

## 10. Not in this PR
Pages becoming chat cards (agents-chat-first section 3), removing the old menu / grid code, agent hint to the server.

## 11. Shipping
Dart + server text = Shorebird patch on the release the phones run. No new icons (all from `askodoxReleaseIcons`).

## 12. After two fresh reviews (2026-12-22) -- BINDING, wins over the sections above
- The doors `/mode`, `/money-home` stay shell tabs (a top-level route would drop the open chat); they listen to the router and
  hop on EVERY visit. Agent is set last. A chat already open -> Home opens the agent list on that agent (`askodoxAgentAskProvider`).
- Auto comes back only from the taps in the menu (other side / other shop), never from a listener.
- Payment voice: one home = Settings (own phone on Me, the shop's on My Business); opened with `askodoxOpenPaymentVoice`.
- Agents with no page for this person are not listed (staff ticks). Not decided while the shop is loading.
- Today's sales / dues / new orders stand under the shop's name in the menu. Customer care + patch number are in Settings.
- Gone on purpose (owner: nothing but old chats in the menu): pins and the "keep on top?" offer, the meeting card (the
  Manager agent has the meeting page), the grid arranging of the guide session.
- Server words: old phones keep the old directions; phones with capability `one_setup` get `one_setup.py`, which wins over
  every older path. The page help (`guide/ask`) takes `one_setup` too.
- The agent ids are the server's, the page lists are the app's own (they group screens, the server groups actions).
- Names stay as the owner approved them ("ఆటో", "షాప్").
- Not done: a warmer name than "షాప్" for hospitals / schools; Android back from Profile goes Home, not to Settings.
