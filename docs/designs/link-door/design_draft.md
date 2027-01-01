# A tapped link opens what it names (2027-01-01)

Owner, on his phone (patch 42), after tapping `askodox.com/s/<his shop>`: "I tapped it. Coming as a customer it must change to the
menu by itself. The My Business page stayed as it was."

## Why it stayed
- Since 2026-11-27 the router sent every `askodox.com/s|p|v/...` to Home and forgot the name in it.
- The app keeps the side used last, so an owner saw My Business again.
- An ordinary customer would have met a second wall: `/order-desk` was "getting ready" for everybody who is not staff.

## What happens now
| Link | Opens |
|---|---|
| `/s/<shop>` (and anything under it that is not below) | that shop's menu, `/order-desk?code=<business id>` |
| `/s/<shop>/print` | its print page |
| `/s/<shop>/o/<order>`, `/p/<item>`, `/v/<video>` | that page of askodox.com inside the app |
| a shop whose owner took the menu off the link | the shop's own web page inside the app |
| a link that is gone | one line saying so + Home |
| any other address | Home only, as before |

- The address never goes further than a name or a number matched by a pattern: `?say=...` and `..` are never passed on.
- The link waits at the door (`AskodoxLinkDoor.waiting`) until the person is signed in and Home stands still for two looks; then the
  page is pushed over Home. Back leads Home. Somebody new signs up first and then sees the shop they came for.
- Who taps a shop's link is its customer, also with a shop of their own: the Me side for this run of the app. The saved side is not
  touched, the next start has it again.
- Counted as a view of the link, like the web page.

## Not in it
- `/t/...` links (delivery tracking, complaint copy) are not in the app's manifest: they open in the browser. Adding them = a native
  release.
- Somebody who has the app but taps in a browser that keeps links to itself still sees the web page.
