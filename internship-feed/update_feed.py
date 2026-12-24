#!/usr/bin/env python3
"""Builds openings.json for the Internship openings widget and uploads it to a GitHub gist.

Sources:
  1. SimplifyJobs' public listings.json (open internship data, updated daily), filtered by the settings below. Tech only.
  2. Reed's job search API (optional): internships in every other field, e.g. engineering, law, finance, policy.
     Needs a key from reed.co.uk/developers/jobseeker, set as the REED_API_KEY secret. UK only.
  3. manual.json next to this script: roles you add by hand, e.g. spring weeks with their deadlines.

Env: GIST_ID and GIST_TOKEN (a token with the "gist" scope). Without them the result is printed instead.
     LOCATIONS (optional): comma-separated place names to keep, e.g. "London, Cambridge, UK" or "New York, NY".
     A role matches if any of its locations contains one of them (case-sensitive). Default: UK.
Run `python3 update_feed.py --self-test` to check the filtering logic.
"""
import base64
import datetime as dt
from itertools import islice
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

# ---- settings: edit these ------------------------------------------------------------
# SimplifyJobs starts a new repo each season (Summer2027-Internships, Summer2028-…); the year follows recruiting_year.
SOURCE_URL = "https://raw.githubusercontent.com/SimplifyJobs/Summer{year}-Internships/dev/.github/scripts/listings.json"
# Where to look: override with the LOCATIONS environment variable (a GitHub Actions variable), no code edit needed.
LOCATION_KEYWORDS = [k.strip() for k in (os.environ.get("LOCATIONS") or "UK, United Kingdom").split(",") if k.strip()]
# Every category the source uses, including its older long names.
CATEGORIES = {"Quant", "Software", "AI/ML/Data", "Hardware", "Product",
              "Software Engineering", "Data Science, AI & Machine Learning", "Product Management"}
# Skip roles aimed at postgraduates, and school-leaver apprenticeships (not open to current university students).
EXCLUDE_TITLE_WORDS = ["PhD", "Master", "Masters", "Master's", "MBA", "Apprentice", "Apprentices", "Apprenticeship",
                       "Apprenticeships"]   # whole words, so "Mastercard" stays
MAX_ITEMS = 300

# Reed: one search per Mercury group the tech source doesn't cover. Key = the "type" Mercury sorts by,
# value = the words searched with "internship" (Reed matches all the words, so keep each search short).
JOB_SEARCHES = {
    "Engineering internship": ["engineering internship", "engineering placement", "engineering summer"],
    "Research internship": ["research internship", "research placement"],
    "Banking internship": ["finance internship", "banking internship", "accounting placement"],
    "Consulting internship": ["consulting internship", "consulting placement"],
    "Law vacation scheme": ["legal internship", "vacation scheme", "law work experience"],
    "Policy internship": ["policy internship", "government internship"],
    "Charity internship": ["charity internship", "charity placement"],
    "Media internship": ["media internship", "journalism internship"],
    "Marketing internship": ["marketing internship", "marketing placement"],
}
PER_TYPE = 40
# The title must say it's for students, so graduate jobs and senior roles stay out.
STUDENT_TITLE = re.compile(r"\b(intern|interns|internship|internships|placement|placements|vacation scheme|spring week|"
                           r"summer analyst|insight|work experience|year in industry|industrial placement|undergraduate|"
                           r"summer scheme)\b", re.I)   # not bare "student": "Student Support Officer" is a staff job
# Staff jobs that run internships, not internships: "Supported Internships Manager", "Placement Coordinator".
STAFF_TITLE = re.compile(r"\b(supported internships?|(internships?|placements?) (manager|co-?ordinator|officer|lead|tutor|"
                         r"supervisor|advisor|adviser|mentor|coach|administrator|assistant))\b", re.I)
# Job boards that post other firms' roles under their own name (the real firm isn't in the data).
JOB_BOARDS = {"efinancialcareers"}
# ---------------------------------------------------------------------------------------

# Whole words only, so "RBC Embark" isn't caught by "MBA" and "Mastercard" isn't caught by "Master".
EXCLUDED = re.compile(r"\b(" + "|".join(map(re.escape, EXCLUDE_TITLE_WORDS)) + r")(?!\w)", re.I)

HERE = os.path.dirname(os.path.abspath(__file__))


def fetch_json(url, headers=None):
    req = urllib.request.Request(url, headers={"User-Agent": "internship-feed", **(headers or {})})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def recruiting_year(today):
    # From July on, firms are recruiting for next year's roles.
    return today.year + (1 if today.month >= 7 else 0)


def keep(listing, today):
    if not (listing.get("active") and listing.get("is_visible")):
        return False
    if listing.get("category") not in CATEGORIES:
        return False
    if (listing.get("company_name") or "").strip().lower() in JOB_BOARDS:
        return False
    if not any(k in loc for loc in listing.get("locations", []) for k in LOCATION_KEYWORDS):
        return False
    title = listing.get("title", "")
    if EXCLUDED.search(title):
        return False
    years = [int(y) for t in listing.get("terms", []) for y in re.findall(r"\b(20\d\d)\b", t)]
    return not years or max(years) >= recruiting_year(today)   # no year ("N/A") counts as current


def location_text(locations):
    """Up to two matching places (others counted), e.g. "London, UK / Bristol, UK +1"."""
    match = [l for l in locations if any(k in l for k in LOCATION_KEYWORDS)] or locations
    shown = match[:2]
    extra = len(locations) - len(shown)
    return " / ".join(shown) + (f" +{extra}" if extra > 0 else "")


def said(values, *unknown):
    """The values the source really gives, once each. It writes "not known" as "N/A", "Incomplete" or an empty list."""
    values = values if isinstance(values, list) else []
    return list(dict.fromkeys(v for v in values if isinstance(v, str) and v and v not in unknown))


def filter_fields(listing):
    """Optional keys for Mercury's filters (build 48 on; older builds ignore them). Left out when the source doesn't say."""
    places = listing.get("locations", [])
    fields = {
        # Every place you follow, only when location_text shortened the list to "+N".
        "locations": [p for p in places if any(k in p for k in LOCATION_KEYWORDS)] if " +" in location_text(places) else [],
        "terms": said(listing.get("terms"), "N/A"),
        "degrees": said(listing.get("degrees"), "Incomplete"),
        "sponsorship": "".join(said([listing.get("sponsorship")], "Other")),
    }
    return {k: v for k, v in fields.items() if v}


def to_opening(listing):
    return {
        "firm": listing["company_name"],
        "role": listing["title"],
        "type": f'{listing["category"]} internship',
        "location": location_text(listing.get("locations", [])),
        "closes": None,
        "posted": dt.datetime.fromtimestamp(listing["date_posted"], dt.timezone.utc).strftime("%Y-%m-%d"),
        "url": listing.get("url", ""),
        **filter_fields(listing),
    }


def reed_search(key, keywords):
    q = urllib.parse.urlencode({"keywords": keywords, "resultsToTake": 100})
    auth = base64.b64encode(f"{key}:".encode()).decode()        # key as the user name, empty password
    return fetch_json(f"https://www.reed.co.uk/api/1.0/search?{q}", {"Authorization": f"Basic {auth}"}).get("results", [])


def reed_date(s):
    """Reed writes dates as dd/mm/yyyy. None when missing or unreadable (a guess would show a false NEW badge)."""
    try:
        return dt.datetime.strptime(s, "%d/%m/%Y").date().isoformat()
    except (TypeError, ValueError):
        return None


def job_board_openings(search, today):
    """Student roles for each group in JOB_SEARCHES, and how many searches failed.
    `search(keywords)` returns Reed results (swapped in self-test)."""
    out, seen, failed = [], set(), 0
    for kind, queries in JOB_SEARCHES.items():
        kept = 0
        for keywords in queries:
            try:
                results = search(keywords)
            except Exception as e:   # one failed search shouldn't stop the rest of the feed
                print(f"Reed search {keywords!r} failed: {e}", file=sys.stderr)
                failed += 1
                continue
            before = kept
            for r in results:
                title = (r.get("jobTitle") or "").strip()
                firm = (r.get("employerName") or "").strip()
                if (not (title and firm and STUDENT_TITLE.search(title)) or EXCLUDED.search(title) or STAFF_TITLE.search(title)
                        or firm.lower() in JOB_BOARDS):
                    continue
                place = (r.get("locationName") or "").strip()
                closes = reed_date(r.get("expirationDate"))
                if closes and closes < today.isoformat():
                    continue     # closed: not "Rolling"
                key = (firm.lower(), title.lower(), place.lower())   # the same role in two cities is two rows
                if key in seen or kept >= PER_TYPE:
                    continue
                seen.add(key)
                kept += 1
                out.append({"firm": firm, "role": title, "type": kind,
                            "location": f"{place}, UK" if place else "",
                            "closes": closes,
                            "posted": reed_date(r.get("date")),
                            "url": r.get("jobUrl") or (f"https://www.reed.co.uk/jobs/{r['jobId']}" if r.get("jobId") else "")})
            # Shows in the Actions log, so a thin search is easy to spot and reword.
            print(f"Reed {keywords!r}: {len(results)} results, {kept - before} kept", file=sys.stderr)
    return out, failed


def fetch_listings(today, fetch=fetch_json):
    """This season's SimplifyJobs listings. Early in a season the new repo may not exist yet: use last season's."""
    year = recruiting_year(today)
    try:
        return fetch(SOURCE_URL.format(year=year))
    except urllib.error.HTTPError as e:
        if e.code != 404:
            raise
        print(f"Summer{year} repo not found; using Summer{year - 1}", file=sys.stderr)
        return fetch(SOURCE_URL.format(year=year - 1))


def safe_opening(listing, today):
    """to_opening for listings that pass keep(), or None for a broken one (logged, not fatal)."""
    try:
        if keep(listing, today):
            return to_opening(listing)
    except Exception as e:   # one malformed listing shouldn't stop the update
        print(f"Skipped a broken listing ({e!r}): {str(listing)[:120]}", file=sys.stderr)
    return None


def manual_problems(m):
    """What's wrong with one manual.json entry: it needs a firm and a role, dates written "yyyy-mm-dd" (the only form
    the app reads) and a web link. Everything but firm and role may be left out, null or ""."""
    if not isinstance(m, dict):
        return ["isn't a role in {...}"]
    problems = [f'needs a "{k}" in quotes' for k in ("firm", "role") if not (isinstance(m.get(k), str) and m[k].strip())]
    for key in ("closes", "posted", "type", "location", "url"):
        v = m.get(key)
        if v in (None, ""):
            continue
        if not isinstance(v, str):
            problems.append(f'"{key}" must be in quotes, not {v!r}')
        elif key in ("closes", "posted"):
            try:
                if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", v):
                    raise ValueError
                dt.date.fromisoformat(v)   # also rejects 2027-02-29
            except ValueError:
                problems.append(f'"{key}" is "{v}", which isn\'t a real date written like "2027-01-15"')
        elif key == "url" and not re.match(r"https?://\S", v.strip(), re.I):
            problems.append(f'"url" is "{v}", which doesn\'t start with https://')
    for key in ("locations", "terms", "degrees"):
        if m.get(key) and not (isinstance(m[key], list) and all(isinstance(v, str) for v in m[key])):
            problems.append(f'"{key}" must be a list like ["..."], not {m[key]!r}')
    if not isinstance(m.get("sponsorship") or "", str):
        problems.append(f'"sponsorship" must be in quotes, not {m["sponsorship"]!r}')
    return problems


def read_manual(text):
    """The roles in manual.json. Any mistake raises ValueError naming every bad entry, so the run stops and the
    published list stays as it was, instead of quietly losing a role."""
    try:
        manual = json.loads(text)
    except json.JSONDecodeError as e:
        raise ValueError(f"manual.json isn't valid JSON: {e.msg} at line {e.lineno}, column {e.colno}. "
                         "Look for a missing or extra comma or quote there or just before.")
    if not isinstance(manual, list):
        raise ValueError("manual.json must be a list of roles: [ {...}, {...} ]")
    bad = []
    for i, m in enumerate(manual, 1):
        name = " - ".join(str(m[k]) for k in ("firm", "role") if m.get(k)) if isinstance(m, dict) else repr(m)[:60]
        bad += [f"  entry {i} ({name or 'no name'}): {p}" for p in manual_problems(m)]
    if bad:
        raise ValueError("manual.json has mistakes:\n" + "\n".join(bad))
    return manual


def open_manual(m, today):
    """A checked entry with "" dates as null (rolling, in the app), or None once its deadline has passed."""
    m = {**m, "closes": m.get("closes") or None, "posted": m.get("posted") or None}
    return None if m["closes"] and m["closes"] < today.isoformat() else m


def same_role(o):
    """The same role posted under two links (or twice by the source) shows once; two cities are two rows."""
    return tuple(str(o.get(k) or "").strip().lower() for k in ("firm", "role", "location"))


def build(listings, manual, today, extra=()):
    seen = set()
    def first(rows):   # lazy, so a row is only marked seen once it's actually kept
        return (o for o in rows if not ((k := same_role(o)) in seen or seen.add(k)))
    still_open = list(first(m for m in (open_manual(m, today) for m in manual) if m))
    auto = [(o, l.get("date_posted")) for l in listings if (o := safe_opening(l, today))]
    auto.sort(key=lambda p: p[1] if isinstance(p[1], (int, float)) else 0, reverse=True)
    # Duplicates removed before the cap, so they don't push roles out; a role cut by the cap can still come from Reed.
    openings = list(islice(first(o for o, _ in auto), MAX_ITEMS))
    return still_open + openings + list(first(extra))


def stamp(openings, now):
    """Adds when this list was made to its first role, so Mercury can warn when the updates stop. An extra key on a
    role, not a new shape: the file stays a plain list of roles, and older Mercury builds ignore keys they don't know."""
    return [{**openings[0], "feed_updated": now.strftime("%Y-%m-%dT%H:%M:%SZ")}, *openings[1:]]


def source_problem(listings, kept_auto, reed_failed, reed_searches):
    """Why the new feed shouldn't replace the published one, or None. A source that broke (changed format, all
    searches failed) would otherwise shrink the shared list to whatever the other sources still found."""
    if listings and not kept_auto:
        return f"SimplifyJobs returned {len(listings)} listings but none could be used (format change?)"
    if reed_searches and reed_failed == reed_searches:
        return f"all {reed_searches} Reed searches failed"
    return None


def upload(content, gist_id, token):
    body = json.dumps({"files": {"openings.json": {"content": content}}}).encode()
    req = urllib.request.Request(
        f"https://api.github.com/gists/{gist_id}", data=body, method="PATCH",
        headers={"Authorization": f"Bearer {token}", "Accept": "application/vnd.github+json",
                 "User-Agent": "internship-feed"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.status


def self_test():
    today = dt.date(2026, 12, 19)
    base = {"active": True, "is_visible": True, "category": "Quant", "locations": ["London, UK"],
            "terms": ["Summer 2027"], "title": "Quant Trader Intern", "company_name": "A",
            "date_posted": 1797000000, "url": "https://example.com"}
    assert keep(base, today)
    assert not keep({**base, "active": False}, today)
    assert not keep({**base, "locations": ["New York, NY"]}, today)
    assert keep({**base, "category": "Hardware"}, today)
    assert keep({**base, "category": "Product"}, today)
    assert not keep({**base, "category": "Something new"}, today)     # unknown categories stay out
    assert not keep({**base, "title": "Electronics Engineer Apprentice"}, today)
    assert not keep({**base, "title": "Level 6 Degree Apprenticeship"}, today)
    assert keep({**base, "title": "RBC Embark Summer Intern"}, today)            # "MBA" inside a word
    assert keep({**base, "category": "Software Engineering"}, today)
    assert not keep({**base, "title": "Quant Researcher PhD Intern"}, today)
    assert not keep({**base, "terms": ["Summer 2026"]}, today)      # last summer's role
    assert keep({**base, "terms": ["N/A"]}, today)
    assert not keep({**base, "company_name": "eFinancialCareers"}, today)   # a job board, not the firm
    newer = {**base, "company_name": "B", "date_posted": 1798000000}
    manual = [{"firm": "M", "role": "Spring week", "closes": "2027-01-10"},
              {"firm": "Old", "role": "Spring week", "closes": "2026-12-01"}]
    out = build([base, newer], manual, today)
    assert [o["firm"] for o in out] == ["M", "B", "A"], out              # past manual entry dropped, newest first
    assert out[1]["posted"] and out[1]["closes"] is None
    assert out[1]["location"] == "London, UK"
    many = [{**base, "company_name": f"C{i}", "date_posted": 1797000000 + i} for i in range(MAX_ITEMS + 5)]
    assert len(build(many, [], today)) == MAX_ITEMS                    # capped
    assert to_opening({**base, "category": "Hardware"})["type"] == "Hardware internship"
    assert location_text(["Palo Alto, CA", "Bristol, UK", "Remote in USA", "Warrington, UK"]) == "Bristol, UK / Warrington, UK +2"
    assert location_text(["London, UK", "Paris, France"]) == "London, UK +1"
    assert location_text(["Paris, France"]) == "Paris, France"        # no match: show what there is
    fake = [
        {"jobId": 1, "jobTitle": "Summer Engineering Internship", "employerName": "Arup", "locationName": "London",
         "date": "01/12/2026", "expirationDate": "15/01/2027", "jobUrl": "https://x/1"},
        {"jobTitle": "Senior Mechanical Engineer", "employerName": "Arup"},             # not for students
        {"jobId": 3, "jobTitle": "Engineering Internship", "employerName": "Arup", "expirationDate": "01/01/2020"},   # closed
        {"jobId": 5, "jobTitle": "Engineering Internship", "employerName": "Arup", "locationName": "Leeds"},
        {"jobId": 6, "jobTitle": "Summer Engineering Internship", "employerName": "Arup", "locationName": "London"},   # same city: dup
        {"jobTitle": "PhD Research Internship", "employerName": "Lab Co"},              # postgraduate
        {"jobTitle": "Legal Vacation Scheme", "employerName": ""},                      # no firm
    ]
    calls = []
    def search(keywords):
        calls.append(keywords)
        if keywords == "legal internship":
            raise OSError("boom")                       # one failing search is skipped, the rest still run
        return fake if keywords == "engineering internship" else []
    got, failed = job_board_openings(search, today)
    assert failed == 1
    assert len(calls) == sum(len(q) for q in JOB_SEARCHES.values()), calls
    assert got[0] == {"firm": "Arup", "role": "Summer Engineering Internship", "type": "Engineering internship",
                      "location": "London, UK", "closes": "2027-01-15", "posted": "2026-12-01", "url": "https://x/1"}, got[0]
    assert [o["role"] for o in got] == ["Summer Engineering Internship", "Engineering Internship"], got   # deduped
    assert got[1]["posted"] is None and got[1]["url"] == "https://www.reed.co.uk/jobs/5"   # closed role dropped
    assert build([], [], today, got)[-1]["role"] == "Engineering Internship"
    assert keep({**base, "title": "Mastercard Software Intern"}, today)
    assert not keep({**base, "title": "Master's Quant Intern"}, today) and not keep({**base, "title": "Masters Intern"}, today)
    assert STUDENT_TITLE.search("Year in Industry Placement – Civil") and STUDENT_TITLE.search("Law Work Experience Week")
    assert not STUDENT_TITLE.search("Student Support Officer") and not STUDENT_TITLE.search("Graduate Civil Engineer")
    # Broken listings are skipped, the rest kept.
    broken = [{**base, "company_name": "Good"}, {**base, "company_name": None, "title": None}, {**base, "date_posted": "x"},
              {"active": True, "is_visible": True, "category": "Quant", "locations": ["London, UK"], "title": "No firm"}]
    good = {"firm": "Ok", "role": "Spring week", "closes": "", "url": "https://example.com"}
    out = build(broken, read_manual(json.dumps([good])), today)
    assert [o["firm"] for o in out] == ["Ok", "Good"], out   # bad date_posted, no title, no firm: skipped
    assert out[0]["closes"] is None
    # Any mistake in manual.json stops the run, with an error that names the entry.
    def manual_error(text):
        try:
            read_manual(text)
        except ValueError as e:
            return str(e)
        raise AssertionError(f"accepted: {text}")
    for bad, words in [({"role": "No firm"}, "firm"), ({"firm": "", "role": "Empty firm"}, "firm"), ({"firm": 123, "role": "R"}, "firm"),
                       ({"firm": "X"}, "role"), ("not an object", "not an object"), ({"firm": "X", "role": "Y", "closes": "10/01/2027"}, "closes"),
                       ({"firm": "Num", "role": "R", "closes": 20270110}, "closes"), ({"firm": "Basic", "role": "R", "closes": "20270110"}, "closes"),
                       ({"firm": "Leap", "role": "R", "closes": "2027-02-29"}, "2027-02-29"), ({"firm": "P", "role": "R", "posted": "soon"}, "posted"),
                       ({"firm": "L", "role": "R", "url": "www.example.com"}, "https://"), ({"firm": "T", "role": "R", "type": 1}, "type"),
                       ({"firm": "D", "role": "R", "degrees": "PhD"}, "degrees"), ({"firm": "S", "role": "R", "sponsorship": 1}, "sponsorship")]:
        error = manual_error(json.dumps([good, bad]))
        assert "entry 2" in error and words in error and "entry 1" not in error, error
    assert "entry 1" in (e := manual_error('[{"firm": "A"}, {"role": "B"}]')) and "entry 2" in e   # every mistake at once
    assert "line 2" in manual_error('[{"firm": "A", "role": "R"}\n {"firm": "B", "role": "R"}]')    # missing comma
    assert "list" in manual_error('{"firm": "A", "role": "R"}')
    assert read_manual("[]") == [] and read_manual('[{"firm": "A", "role": "R", "url": null, "degrees": "", "sponsorship": ""}]')
    # The run time goes on the first role only; the list keeps its shape.
    stamped = stamp(out, dt.datetime(2026, 12, 19, 6, 17, tzinfo=dt.timezone.utc))
    assert stamped[0] == {**out[0], "feed_updated": "2026-12-19T06:17:00Z"} and stamped[1:] == out[1:]
    # The season follows the recruiting year; a missing new repo falls back to last season's.
    asked = []
    def fake_fetch(url):
        asked.append(url)
        if "Summer2028" in url:
            raise urllib.error.HTTPError(url, 404, "Not Found", None, None)
        return []
    fetch_listings(dt.date(2027, 7, 1), fake_fetch)
    assert ["2028" in asked[0], "2027" in asked[1]] == [True, True], asked
    asked.clear(); fetch_listings(dt.date(2027, 6, 30), fake_fetch)
    assert len(asked) == 1 and "Summer2027" in asked[0], asked
    # Duplicates (same firm, role and place under another link) show once, and don't count towards the cap.
    dup = [{**base, "url": "https://a"}, {**base, "url": "https://b", "date_posted": 1796000000},
           {**base, "locations": ["Leeds, UK"], "url": "https://c"}]
    assert [o["url"] for o in build(dup, [], today)] == ["https://a", "https://c"]
    assert len(build(many + [{**base, "company_name": "C0", "date_posted": 1}] * 3, [], today)) == MAX_ITEMS
    cut = {**base, "company_name": "Late", "date_posted": 1}    # oldest, so past the cap
    assert build(many + [cut], [], today, [{"firm": "Late", "role": cut["title"], "location": "London, UK"}])[-1]["firm"] == "Late"
    # Staff jobs and job-board names stay out.
    staff = [{"jobTitle": "Supported Internships Manager", "employerName": "Council"},
             {"jobTitle": "Placement Coordinator", "employerName": "Uni"},
             {"jobTitle": "Markets Summer Internship", "employerName": "eFinancialCareers"},
             {"jobTitle": "Marketing Assistant Intern", "employerName": "Brand Co"}]
    got, _ = job_board_openings(lambda k: staff if k == "marketing internship" else [], today)
    assert [o["firm"] for o in got] == ["Brand Co"], got
    # Fields for the app's filters: only what the source says, and never a reason to lose the role.
    assert set(to_opening(base)) == {"firm", "role", "type", "location", "closes", "posted", "url", "terms"}
    full = to_opening({**base, "terms": ["Spring 2027", "Spring 2027", "N/A"], "degrees": ["Bachelor's", "PhD"], "sponsorship": "Offers Sponsorship",
                       "locations": ["London, UK", "Leeds, UK", "Paris, France", "York, UK"]})
    assert (full["terms"], full["degrees"], full["sponsorship"]) == (["Spring 2027"], ["Bachelor's", "PhD"], "Offers Sponsorship"), full
    assert full["location"] == "London, UK / Leeds, UK +2" and full["locations"] == ["London, UK", "Leeds, UK", "York, UK"], full
    vague = {**base, "terms": ["N/A"], "degrees": ["Incomplete"], "sponsorship": "Other"}
    for odd in (vague, {**vague, "degrees": []}, {**vague, "degrees": None, "sponsorship": None}, {**vague, "degrees": "PhD", "sponsorship": 3}):
        assert not {"locations", "terms", "degrees", "sponsorship"} & set(safe_opening(odd, today)), odd
    # A broken source stops the upload instead of shrinking the feed.
    assert source_problem([base], [], 0, 0) and source_problem([], [], 21, 21)
    assert source_problem([base], [base], 20, 21) is None and source_problem([], [], 0, 0) is None
    print("self-test OK")


def main():
    if "--self-test" in sys.argv:
        return self_test()
    today = dt.date.today()
    manual_path = os.path.join(HERE, "manual.json")
    try:   # first, so a typo shows at once
        manual = []
        if os.path.exists(manual_path):
            with open(manual_path, encoding="utf-8") as f:
                manual = read_manual(f.read())
    except ValueError as e:
        sys.exit(f"{e}\nNothing was uploaded: the published list stays as it was.")
    listings = fetch_listings(today)
    reed_key = os.environ.get("REED_API_KEY")
    extra, reed_failed = job_board_openings(lambda k: reed_search(reed_key, k), today) if reed_key else ([], 0)
    print(f"Reed: {len(extra)} roles" if reed_key else "Reed: no key set, skipped", file=sys.stderr)
    kept_auto = [o for l in listings if (o := safe_opening(l, today))]
    problem = source_problem(listings, kept_auto, reed_failed, sum(map(len, JOB_SEARCHES.values())) if reed_key else 0)
    if problem:
        sys.exit(f"{problem}; leaving the gist unchanged.")
    openings = build(listings, manual, today, extra)
    if not openings:
        # Never overwrite a working feed with an empty one (e.g. the source changed format).
        sys.exit("No openings found; leaving the gist unchanged.")
    content = json.dumps(stamp(openings, dt.datetime.now(dt.timezone.utc)), indent=1, ensure_ascii=False)
    gist_id, token = os.environ.get("GIST_ID"), os.environ.get("GIST_TOKEN")
    if not (gist_id and token):
        print(content)
        print(f"\n{len(openings)} openings (GIST_ID/GIST_TOKEN not set, so nothing uploaded)", file=sys.stderr)
        return
    print(f"Uploaded {len(openings)} openings, HTTP {upload(content, gist_id, token)}")


if __name__ == "__main__":
    main()
