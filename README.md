<p align="center"><img src="docs/icon.png" alt="Mercury app icon: a white winged boot on blue" width="128"></p>

<h1 align="center">Mercury</h1>

<p align="center"><b>Your coursework deadlines and open internships on one calendar, with desktop widgets.</b><br>
A free Mac app for students. Works with Moodle and Canvas.</p>

![Mercury showing urgent Moodle and Canvas deadlines next to internships](docs/screenshots/app-dark.jpg)

**Contents:** [What it does](#what-it-does) · [Install](#install) · [Set up](#set-up) ·
[Widgets](#widgets) · [Shortcuts](#keyboard-shortcuts) · [Problems?](#if-something-goes-wrong) · [Advanced](#advanced)

## What it does

- **Everything due, in one place.** Moodle and Canvas assignments sit next to internships and
  spring weeks, each colour-coded. Anything due in the next 72 hours is pinned to the top.
- **Only the roles you care about.** Pick from STEM fields (quant, software, AI/ML, hardware,
  engineering, research and more) and non-STEM ones (finance, consulting, law, policy, charity,
  media, marketing).
- **Search** by company, role, city or course.
- **Filter roles** by location, season, degree and visa sponsorship, from the **Everything** menu at
  the top of the window. Roles that don't say are kept unless you untick **Keep roles that don't say**.
  **Clear filters** shows everything again. Filters don't change the **Applied** tab or the widgets.
  The shared UK list doesn't currently state visa sponsorship, so that choice can be empty.
- **Track your progress.** Star roles, hide ones you don't want, mark applications as sent and
  tick off assignments once submitted. Move each application through **Applied → Online test →
  Interview → Offer**, or mark it **Rejected** or **Withdrawn**, with your own notes. Mercury shows
  the date of each change (hover over **since …** to see them all). Changed your mind about applying?
  Click the green **Applied** button and confirm. This deletes the stage, dates and notes for good.
- **Interview and test dates.** Under **Applied**, click **Add dates**. They appear on the calendar
  while the **Applied** tab is selected, unless the application is rejected or withdrawn.
- **Keep what you star.** If a starred role leaves the internships list, it stays under **Starred**,
  with its link, marked **Not in the list now** or **Closed**.
- **Spot new roles.** A green **NEW** badge marks roles posted today or yesterday.
- **Reminders.** Get a notification an hour, three hours or a day before coursework is due
  (**Settings → Notifications → Remind me**). The same choice covers the interviews and online tests
  you've added. Coursework reminders have a **Mark submitted** button, and **Open in Moodle** or
  **Open in Canvas** when the assignment has a link. If a deadline appears or moves when it's already that close, you
  get one reminder straight away. For all-day deadlines, the count starts from 9am that day. If
  Settings shows an orange note, turn notifications on in **System Settings → Notifications → Mercury**.
- **Hear about new roles.** Turn on **Tell me about new roles** (off by default) under
  **Settings → Notifications**. While Mercury is running, it sends one notification for the new roles
  that match your role types and filters.
- **Stays in the menu bar.** Closing the window leaves Mercury running behind its graduation-cap
  icon, so new deadlines still get reminders. Click the icon to reopen Mercury, change its settings or
  quit.
- **Get ready for interviews.** Click a company's name to open its application page, its
  online-assessment questions or its interview questions.

![Searching for a company and opening its menu: apply, online test questions, interview questions](docs/screenshots/search-menu.jpg)

## Install

Mercury isn't on the App Store, so you build it once with **Xcode**, Apple's free app for making
apps. It takes about 15 minutes, plus Xcode's download.

**You need:** a Mac with macOS 14 (Sonoma) or later, and an Apple ID.

1. **Get Xcode.** Open the **App Store**, search for **Xcode** and click **Get**. When it has
   downloaded, open it once and let it install its extras.
2. **Download Mercury.** On this page, click the green **Code** button, then **Download ZIP**,
   and double-click the ZIP in your Downloads folder to unzip it.
3. **Open it.** In the unzipped folder, double-click **`Mercury.xcodeproj`**.
4. **Sign in.** In Xcode's menu bar, choose **Xcode → Settings → Accounts**, click **+**, choose
   **Apple ID** and sign in. This is free.
5. **Give your copy its own name.** Apple won't let two people's copies share a name, so you
   give yours one made from your own name. You do this twice: once for the app, once for its widgets.
   1. In the column on the left of Xcode, click the blue **Mercury** icon at the very top.
      A settings page opens in the middle.
   2. On that page, find the list headed **TARGETS** and click **Mercury** in it. Then
      click **Signing & Capabilities** along the top of the page.
   3. Click the **Team** menu and choose your name (it says *Personal Team* after it).
   4. Click in the **Bundle Identifier** box, delete what's there and type `com.` then your name,
      then `.mercury`, with no spaces or capitals. For example: `com.alexsmith.mercury`.
   5. Now click **MoodleWidgetExtension** in the **TARGETS** list and do steps 3 and 4 again, typing
      the same name with `.widget` on the end. For example: `com.alexsmith.mercury.widget`.

   If a red message says the name *is not available*, someone already has it: add a number,
   such as `com.alexsmith2.mercury` (and `com.alexsmith2.mercury.widget`).
6. **Run it.** At the top of Xcode, check it says **Mercury** and **My Mac**, then click
   the **▶** button. Mercury opens.

   The first time, your Mac may show a box saying *codesign wants to access key…* This is Xcode
   asking to use the Apple ID you added in step 4 to sign your copy. Type the password you use to
   unlock your Mac (not your Apple ID password) and click **Always Allow**, so it doesn't ask
   again every time.

**Keep it in Applications:** in Xcode's left sidebar, open **Products**, right-click
**Mercury.app**, choose **Show in Finder**, and drag it into your Applications folder.

## Set up

Click **Settings** (top right of Mercury's window), or press **⌘,**. It opens in its own window, and
everything below happens there.

### 1. Add your coursework

Copy your calendar link from Moodle, Canvas or both:

- **Moodle:** **Calendar** → **Export calendar** (bottom of the page) → choose **All courses** →
  **Get calendar URL**, then copy the link.
- **Canvas:** **Calendar** → **Calendar Feed** (on the right), then copy the link.

Paste it under **Course calendar links**. For more than one, put each on its own line.
Your assignments appear straight away.

> **Keep these links private.** Anyone who has one can see your calendar.

### 2. Add internships

Paste this link under **Internships list link**:

```
https://gist.githubusercontent.com/ivyz-28/06afb29c2b3cfa2a44dde83d4b20d014/raw/openings.json
```

It's a shared list of open UK internships and spring weeks that updates itself every 6 hours.
To use your own list instead, see [Your own list of roles](#your-own-list-of-roles).

### 3. Choose your role types

Under **Roles to show**, **STEM** and **Non-STEM**, tick the types you want. **All** / **None**
ticks a whole group. Roles you've applied for always stay under **Applied**, whatever you tick.

<img src="docs/screenshots/settings-roles.jpg" alt="Settings: choosing which role types to show, STEM and non-STEM" width="438">

### 4. Optional: open at login, and back up

- **Open Mercury at login** (under **Menu bar**) is off by default. Turn it on and Mercury starts
  in the menu bar, without a window, when you log in.
- **Backup → Back up…** saves your starred, hidden and applied roles, their stages, dates and notes,
  and your submitted ticks to a file. **Restore…** replaces what Mercury has now with the file's
  contents. Your calendar links are never in it. An older copy of Mercury can't restore a newer backup.

## Widgets

Right-click your desktop, choose **Edit Widgets**, search for **Mercury**, and drag the widgets
out. They use the calendar links and the internships list link you pasted in Mercury's **Settings**,
so there's nothing else to set up. (To show a different calendar or list in one widget, right-click it,
choose **Edit Widget**, and paste that link.)

- **Internship openings** shows internships from the **last 7 days** and every open **spring week**
  (they open months ahead), newest first, with the same **NEW** badge as the app. Roles with no posting
  date come last. It follows your role types and leaves out roles you've hidden or applied for.
- **Deadlines** shows your next Moodle and Canvas due dates. Submitted assignments drop off.

Both come in three sizes, with buttons to scroll, filter by type and show starred roles only.

![Internship openings widget with one role of each type and NEW badges](docs/screenshots/widget-internships.jpg)
![Deadlines widget showing Canvas assignments](docs/screenshots/widget-deadlines.jpg)

## Keyboard shortcuts

| Keys | What they do |
|---|---|
| **⌘F** | Search |
| **⌘R** | Refresh |
| **⌘1** to **⌘4** | Show **Open**, **Starred**, **Applied** or **Hidden** |
| **↑** **↓**, then **Return** | Pick a row, then open its page |
| **⌘,** | Settings |

## If something goes wrong

| What you see | What to do |
|---|---|
| Xcode: *Signing requires a development team* | Do install step 5 for **both** targets. |
| Xcode: the bundle identifier *is not available* | Choose another, such as `com.yourname2.mercury`. |
| The widgets aren't in the widget list | Quit Mercury, run `killall chronod` in Terminal, and open Mercury again. |
| *Moodle (or Canvas) didn't return a calendar* | The link expired or was cut off. Copy it again and paste it in Settings. |
| *One calendar link isn't a web address* | Each link must be complete and start with `https://`. |
| *The internships list link didn't work* | Copy the link from [Add internships](#2-add-internships) again and paste it in Settings. |
| *Last updated 3 hours ago* | Mercury couldn't go online, so it's showing the last copy it saved. It updates once you're back online. |
| *Not updated since …* | The internships list is 2 or more days old, so new roles may be missing. If the list is your own, check its **Actions** page on GitHub. |
| *1 calendar item couldn't be read* | A date in your calendar is broken, so that deadline may be missing. Check Moodle or Canvas itself. |
| A role type is empty, or a starred role is missing | Check that its type is ticked in Settings, or click **Clear filters** above the list. Some types only fill up if your list has them. |
| The widget says *No roles posted this week* or *No new roles in … this week* | Apart from spring weeks, it only shows the last 7 days (the star button shows all your starred roles). Older roles are still in the app. |
| The widget says *No open spring weeks* | Your list has none open right now, apart from any you've hidden or applied for. |

## Advanced

### Your own list of roles

Mercury reads a short online list of roles. The simplest home for one is a free
[GitHub gist](https://gist.github.com): add a file called `openings.json` like this, then use
the gist's **Raw** link, with the long code between `/raw/` and the file name removed so it
always shows the newest version.

```json
[
  {"firm": "Jane Street", "role": "FTTP", "type": "Spring week",
   "closes": "2027-01-10", "location": "London, UK",
   "url": "https://www.janestreet.com/join-jane-street/programs-and-events/"}
]
```

| Field | What it does |
|---|---|
| `firm`, `role` | Required. |
| `type` | Picks the role's group and colour from its words: `"Law vacation scheme"` is Law, `"Investment banking spring week"` is a spring week, anything unrecognised is Other roles. [Full word list](internship-feed/README.md). |
| `closes` | Closing date, `yyyy-mm-dd`. The role disappears after it. |
| `posted` | Posting date, `yyyy-mm-dd`. Sets the widget's order, its last 7 days and the NEW badge. Without it a role comes last in the widget, and one that isn't a spring week shows there only if it has `closes`. |
| `location`, `url` | Shown next to the company; `url` becomes the **Apply** link. |
| `locations`, `terms`, `degrees`, `sponsorship` | Optional, for the filters. [How to write them](internship-feed/README.md#fields-for-the-filters). |

### Fill the list automatically

The [`internship-feed`](internship-feed) folder has a script that rebuilds your list every
6 hours on GitHub, for free. It combines tech internships from
[SimplifyJobs](https://github.com/SimplifyJobs), roles in every other field from
[Reed](https://www.reed.co.uk) (optional), and any roles you add by hand in `manual.json`.

1. Make a **private** GitHub repository and upload the folder's files. Put `update-feed.yml` in
   `.github/workflows/`.
2. Make a gist with an `openings.json` file, and a GitHub token with only the **gist** permission.
3. In the repository's **Settings → Secrets and variables → Actions**, add the secrets `GIST_ID`
   (the code in the gist's address) and `GIST_TOKEN`. For other fields, also add
   `REED_API_KEY` from [reed.co.uk/developers/jobseeker](https://www.reed.co.uk/developers/jobseeker).
4. Optionally add a **variable** called `LOCATIONS`, e.g. `London, Cambridge, UK`. The default is
   the whole UK.
5. Open **Actions → Update internship feed → Run workflow**. After that it runs by itself.

If one of the sources breaks, or `manual.json` has a mistake, that run stops and your list stays as it was. Check the **Actions** page to see why.

Keep the token and key in the repository's secrets only, never in a file.

### How it works

Mercury is written in Swift with SwiftUI and WidgetKit. It downloads your Moodle and Canvas
calendars (`.ics` files) and the openings list directly, with no server or account. Your stars,
hidden and applied roles and chosen role types are shared with the widgets through an App Group.
Interview links come from matching company names against two public GitHub lists.

It also builds for iPhone (iOS 17 or later). Sharing your stars and role types with iPhone
widgets needs Apple's paid developer programme.

## Credits

- Online test (OA) questions: [kevin-2023-code/Tech-OA-Questions](https://github.com/kevin-2023-code/Tech-OA-Questions)
- Interview questions: [snehasishroy/leetcode-companywise-interview-questions](https://github.com/snehasishroy/leetcode-companywise-interview-questions)
- Internship listings: [SimplifyJobs](https://github.com/SimplifyJobs) and [Reed](https://www.reed.co.uk)

Mercury isn't affiliated with the University of Cambridge, Moodle, Canvas or Reed.
