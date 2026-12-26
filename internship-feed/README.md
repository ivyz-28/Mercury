# internship-feed

Builds `openings.json` for the Mercury app and uploads it to a GitHub gist every 6 hours (GitHub Actions).

- **Automatic roles:** open internships from SimplifyJobs' public list, filtered to your locations (UK by default; set the
  `LOCATIONS` repository variable to change it). Categories: Quant, Software, AI/ML/Data, Hardware and Product. Up to
  300 roles, newest first. PhD, Master's, MBA and apprenticeship roles are left out.
- **Every other field (optional):** with a Reed API key, the updater also searches UK internships on reed.co.uk in
  engineering, research, banking and finance, consulting, law, policy, charity, media and marketing (up to 40 each,
  21 searches a run). Get a key at reed.co.uk/developers/jobseeker, then add it as the repository secret `REED_API_KEY`
  (Settings → Secrets and variables → Actions). Without it this step is skipped.
- **Left out:** roles posted by the job board eFinancialCareers (the real firm isn't named), staff jobs that run
  internships (e.g. "Placement Coordinator"), and repeats of the same firm, role and place.
- **Safety stop:** if SimplifyJobs stops sending usable roles, or every Reed search fails, the run stops and the gist keeps
  its last good list.
- **Your own roles:** anything in `manual.json` is added at the top of `openings.json` and dropped after its closing date.
  Mercury sorts them its own way: in the widget, a role with no `posted` date comes last, and one with no `closes` date
  either shows only if it's a spring week (or you've starred it and are showing starred roles only).
- **When it last ran:** the first role also carries `feed_updated` (for example `"2027-01-15T06:17:00Z"`). Mercury warns
  once that is 2 or more days old. A list you write by hand can leave it out.

## Adding roles by hand (`manual.json`)

```json
[
  {"firm": "Linklaters", "role": "Vacation Scheme", "type": "Law vacation scheme",
   "closes": "2027-01-15", "location": "London, UK", "url": "https://..."}
]
```

`firm` and `role` are required text. Dates must be written in quotes as `"2027-01-15"` (year-month-day), and `url` must
start with `https://` or `http://`. `"closes": ""` means rolling. Any mistake, such as `20270115`, `15/01/2027` or a
missing comma, stops the run: the error names each bad entry (or the line), and the gist keeps its last list. Mercury puts each role in a group by the words in its `type`
(checked top to bottom; the first group that matches wins), and only shows the groups a student has switched on in
Settings. Only for roles whose `url` is on reed.co.uk does it look at the `role` title first, and at `type` if the title
matches no group.

| Group in Mercury | Put one of these words in `type` |
|---|---|
| Spring weeks | spring (not "Spring Boot"), or insight + day / week / programme / event |
| Quant | quant, quantitative, trading, trader |
| Law | law, legal, solicitor, barrister, pupillage, paralegal, compliance, "training contract" (and, last of all, vacation) |
| Consulting | consulting, consultancy, consultant |
| Software | software, swe, developer, technology, tech, cyber, cybersecurity, devops, frontend, backend, web, computing, computer |
| AI/ML | ai, ml, artificial, nlp, llm, "machine learning", "deep learning", "data science", "computer vision", "prompt engineer" ("data engineer" counts as Software) |
| Hardware | hardware, electronics, electrical, embedded, fpga, asic, robotics |
| Product | product |
| Marketing & Business | marketing, advertising, brand, relations, pr (and below: business, sales, communications, comms, hr, operations, resources) |
| Policy & Government | policy, government, parliament, parliamentary, politics, political, "civil service", "public sector", "public affairs"; also "AI" together with policy, governance, ethics or regulation |
| Consulting | strategy |
| Banking & Finance | banking, bank, finance, financial, investment, markets, accounting, accountancy, accountant, audit, insurance, actuarial, asset, wealth, equity, hedge, tax, economics |
| Charity | charity, charities, nonprofit, ngo, volunteering, humanitarian, "non profit", "not for profit" |
| Media & Arts | media, arts, art, journalism, publishing, editorial, film, tv, television, theatre, music, museum |
| Engineering | engineering, engineer, engineers, mechanical, civil, aerospace, chemical, structural, manufacturing, materials, surveying |
| Research | research, researcher, urop, lab |
| Other roles | anything else |

Examples: `"Law vacation scheme"`, `"Investment banking spring week"` (a spring week), `"Civil Service internship"`
(Policy & Government), `"Structural engineering internship"` (Engineering).

## Fields for the filters

Four optional fields feed Mercury's filters. Roles from SimplifyJobs get them automatically when the source says; Reed's
don't have them. You can add them in `manual.json` too:

```json
[
  {"firm": "Example Ltd", "role": "Software Intern", "location": "London, UK",
   "terms": ["Summer 2027"], "degrees": ["Bachelor's", "Master's"], "sponsorship": "Offers Sponsorship"}
]
```

- `terms` (the season) and `degrees` are lists of text in quotes; `sponsorship` is text in quotes. The wrong shape stops
  the run, like any other mistake.
- `locations` is a list of every place, for when `location` leaves some out (`"London, UK +2"`). If it's there, the
  location filter uses it instead of `location`, so list them all.
- Spell values the same way each time, or the filter menu shows them as separate choices.

## Checking it

`python3 update_feed.py --self-test` checks the filtering. Running it without `GIST_ID`/`GIST_TOKEN` prints the feed
instead of uploading it.
