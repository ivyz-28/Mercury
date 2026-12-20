<p align="center"><img src="docs/icon.png" alt="Mercury app icon: a white winged boot on blue" width="128"></p>

<h1 align="center">Mercury</h1>

**Your Moodle and Canvas deadlines and open internships on one calendar, with desktop widgets.**

Mercury is a free Mac app for students. It shows every Moodle or Canvas assignment and every open
internship or spring week in one colour-coded list, pins anything due in the next 72 hours
to the top, and keeps two widgets on your desktop up to date.

![Mercury showing urgent Moodle deadlines and internships](docs/screenshots/app-dark.jpg)

## What you can do

- **See everything due**, colour-coded: coursework (Moodle and Canvas), spring weeks, quant,
  software, AI/ML.
  Click a colour under the calendar to show only that type.
- **Never miss a deadline:** anything due in under 72 hours is pinned to the top as Urgent.
- **Track applications:** star roles, hide ones you don't want, and tick them off as applied.
- **Tick off assignments** when you've submitted them.
- **Click a company's name** to open its application page, its online-assessment (OA)
  questions or its interview questions.
- **Light or dark mode**, set in Settings.

![Clicking a company name: apply, OA questions, interview questions](docs/screenshots/company-menu.jpg)

### Desktop widgets

Two widgets, each in small, medium and large. They hide roles you've hidden or applied for,
and have buttons to scroll, filter by type and show only starred roles.

![Internship openings widget](docs/screenshots/widget-internships.jpg)
![Deadlines widget](docs/screenshots/widget-moodle.jpg)

## Install

Mercury isn't on the App Store, so you build it on your Mac with Xcode, Apple's free app
for making apps. It takes about 15 minutes, plus the time Xcode takes to download.

**You need:** a Mac running macOS 14 (Sonoma) or later, and an Apple ID.

### 1. Install Xcode

Open the **App Store**, search for **Xcode** and click **Get**. It's a large download, so
this can take a while. Open Xcode once when it's finished and let it install its extras.

### 2. Download Mercury

On this page, click the green **Code** button, then **Download ZIP**. Open your Downloads
folder and double-click the ZIP to unzip it.

### 3. Open it in Xcode

In the unzipped folder, double-click **`MoodleDeadlines.xcodeproj`**. Xcode opens the project.

### 4. Sign in with your Apple ID

In Xcode's menu bar, choose **Xcode → Settings → Accounts**, click **+**, choose
**Apple ID** and sign in. This is free and doesn't need a paid developer account.

### 5. Make the app yours

Apple needs each copy of an app to have its owner's name on it. In Xcode:

1. In the left sidebar, click the blue **MoodleDeadlines** icon at the very top.
2. Under **Targets**, click **MoodleDeadlines**, then the **Signing & Capabilities** tab.
    - **Team:** choose your name (it will say *Personal Team*).
    - **Bundle Identifier:** change it to `com.yourname.mercury`, using your own name.
3. Click the **MoodleWidgetExtension** target and do the same.
    - **Team:** your name again.
    - **Bundle Identifier:** `com.yourname.mercury.widget` (the same as above plus `.widget`).

### 6. Run it

At the top of Xcode, make sure it says **MoodleDeadlines** and **My Mac**, then click the
**▶ Run** button. If your Mac asks for your password, enter your Mac login password and
click **Always Allow**. Mercury opens.

**To keep Mercury in your Applications folder:** in Xcode's left sidebar, open **Products**,
right-click **Mercury.app**, choose **Show in Finder**, and drag it into Applications.

## Set up

### Add your coursework (Moodle, Canvas or both)

First copy your calendar link:

- **Moodle:** open **Calendar**, then **Export calendar** at the bottom of the page. Choose
  **All courses** and a time range, click **Get calendar URL**, and copy the link.
- **Canvas:** open **Calendar**, click **Calendar Feed** on the right, and copy the link.

Then in Mercury, click the **gear** button, paste the link under **Course calendar links**,
and click **Done**. To add more than one, put each link on its own line.

Keep these links private: anyone who has one can see your calendar.

### Add internships

Under **Openings feed URL** in Settings, paste a link to a list of roles. See
[The openings list](#the-openings-list) below for how to make one.

### Add the widgets

Right-click your desktop, choose **Edit Widgets**, search for **Mercury**, and drag the
widgets onto your desktop. Then right-click each widget, choose **Edit Widget**, and paste
the same link you used in Settings. For the **Deadlines** widget you can paste several
calendar links, separated by spaces.

## If something goes wrong

| Problem | Fix |
|---|---|
| Xcode says *Signing requires a development team* | Do step 5: choose your team for **both** targets. |
| Xcode says the bundle identifier *is not available* | Pick a different one, such as `com.yourname2.mercury`. |
| The widgets aren't in the widget list | Quit Mercury, then run `killall chronod` in Terminal and open Mercury again. |
| *The feed URL didn't return data* | Open the link in your browser to check it works. |
| *Moodle didn't return a calendar* or *Canvas didn't return a calendar* | The link has expired or was copied wrongly. Copy it again from Moodle or Canvas and paste it in Settings. |
| *One calendar link isn't a web address* | Each link must be a whole web address, starting with `https://`. Check for missing or extra characters. |

## The openings list

Mercury reads a simple online list of roles in JSON format. The easiest place to keep one
is a free [GitHub gist](https://gist.github.com): use its **Raw** link, and delete the long
code between `/raw/` and the file name so the link always shows the newest version.

```json
[
  {"firm": "Jane Street", "role": "FTTP", "type": "Spring week",
   "closes": "2027-01-10", "location": "London, UK",
   "url": "https://www.janestreet.com/join-jane-street/programs-and-events/"}
]
```

Only `firm` and `role` are required. `type` sets the colour, dates are written
`yyyy-mm-dd`, and `url` becomes the **Apply** link. Roles disappear after their closing date.

## How it works

Mercury is written in Swift with SwiftUI and WidgetKit. It downloads your Moodle and Canvas
calendars (`.ics` files) and the openings list straight from your Mac, with no server or account.
Your starred, hidden and applied roles are stored in a shared App Group so the widgets can
follow them. Company links come from matching firm names against two public GitHub repos.

It also builds for iPhone (iOS 17 or later), but sharing starred and applied roles with iPhone
widgets needs Apple's paid developer programme.

## Credits

- OA questions: [kevin-2023-code/Tech-OA-Questions](https://github.com/kevin-2023-code/Tech-OA-Questions)
- Interview questions: [snehasishroy/leetcode-companywise-interview-questions](https://github.com/snehasishroy/leetcode-companywise-interview-questions)
- Internship listings: [SimplifyJobs](https://github.com/SimplifyJobs)

Mercury isn't affiliated with the University of Cambridge, Moodle or Canvas.
