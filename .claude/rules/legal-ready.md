# Law and Play Store ready, always (owner 2027-01-01)

- Owner, with a reel "20 things so your site does not get sued": "whenever a build goes to Play, all of this must be ready and corrected;
  even when I forget, the agent must not; when we change something, this changes at once."
- THE CHECK = `tool/legal_ready.py` (no key, no net). Facts = `docs/legal/register.json`, words = `website/pages.py`. It runs on every pull
  request, every night, and inside both workflows that make a file for Play (there also on the finished .aab). Red = no file for Play.
- SAME CHANGE: a new permission, package, outside service, cookie, picture folder, or an opened door (`doors`: own plans, bank mails, finance
  offers, screen-off camera, screen guide) brings its policy words, its register row, `data_notices.py` when data is kept, and a
  raised `policies_effective_date`; then `python3 tool/legal_ready.py --policies-read`. Never only the register row to make it green.
- Policy words say what the code does TODAY: read the code first. A feature taken out of the app leaves the policy too.
- The check cannot read meaning. When a feature starts to use data in a new way without a new permission (a camera page that now sends
  pictures, health or staff data, a longer keeping time), compare the policy by eye: that is how the camera and Bluetooth lines went wrong.
- PLAY CONSOLE is the owner's: when the register's `play` words of a changed row matter, tell him in Telugu, one tap a message, what to change
  there (Data safety, declarations, financial features). Never say Play or a lawyer approved something.
- Read every `laws_every_days` days: the named laws and Google Play's policy page; then raise `laws_read_on`.
- It is not legal advice, and a green check is not a promise. Say so when he asks "are we safe now?".
