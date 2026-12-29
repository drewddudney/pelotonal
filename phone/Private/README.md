# Your own build

Everything in this folder stays on your Mac: git keeps only this page and the two examples. The app builds without any of
it, as a new app for anybody.

## App.xcconfig

Copy `App.example.xcconfig` to `App.xcconfig` and put your own values in.

| Setting | What it is |
| --- | --- |
| `APP_ID` | The app's bundle id. The widgets, the Watch app, the lock extensions, the app group and the keychain follow it. |
| `DEVELOPMENT_TEAM` | Your team in Xcode. |
| `USE_ICLOUD` | `YES` adds the iCloud entitlement. Only for a bike that keeps its rides in your own iCloud container. |
| `OWN_CONTAINER` | That container's id. |
| `NEEDS_HOUSEHOLD` | `YES` stops a build that lacks `Household.json`, so that a household's own app never goes out without it. |

Without `USE_ICLOUD` nothing in the app asks iCloud, and nothing is said about it.

## Household.json

Most homes don't need it: people, machines, the race and the club come from the home's server. It is for a household whose
phones were set up before their server could say all that. Its app keeps the people, the pairings and the rides that are
already on the phones. `Household.example.json` shows every field.

| Field | What it is |
| --- | --- |
| `servers` | The addresses of this household's server. The rest of the file counts only there. |
| `timeZone` | Where the home's days and months begin, until the server says so. |
| `coach` | `name` and `address` of a coach that isn't behind the server yet. |
| `people` | `id` as the phones and iCloud saved it, `keys` on the server (the one from before and the new one), `name`, `color`, `bikeSlot`, `tonalSlot`. |
| `race` | The rules of each month (`from`, `counts`, `challenges`, `dollars`, `percent` by key), and `challengesFrom`, the Monday the weekly challenges began. They hold until the server sends a race. |
| `club` | `name` and `url` of the gym or studio whose classes you ride. |
| `picturedGame` | A word in a bike game's name. Rides of it show `Household.jpg` from this folder, 1086 by 588. |
