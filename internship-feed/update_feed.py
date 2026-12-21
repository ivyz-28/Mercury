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
# ---------------------------------------------------------------------------------------

# Whole words only, so "RBC Embark" isn't caught by "MBA" and "Mastercard" isn't caught by "Master".
EXCLUDED = re.compile(r"\b(" + "|".join(map(re.escape, EXCLUDE_TITLE_WORDS)) + r")(?!\w)", re.I)

HERE = os.path.dirname(os.path.abspath(__file__))


def fetch_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": "internship-feed"})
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


def to_opening(listing):
    return {
        "firm": listing["company_name"],
        "role": listing["title"],
        "type": f'{listing["category"]} internship',
        "location": location_text(listing.get("locations", [])),
        "closes": None,
        "posted": dt.datetime.fromtimestamp(listing["date_posted"], dt.timezone.utc).strftime("%Y-%m-%d"),
        "url": listing.get("url", ""),
    }


def reed_search(key, keywords):
    q = urllib.parse.urlencode({"keywords": keywords, "resultsToTake": 100})
    auth = base64.b64encode(f"{key}:".encode()).decode()        # key as the user name, empty password
    req = urllib.request.Request(f"https://www.reed.co.uk/api/1.0/search?{q}",
                                 headers={"Authorization": f"Basic {auth}", "User-Agent": "internship-feed"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r).get("results", [])


def reed_date(s):
    """Reed writes dates as dd/mm/yyyy. None when missing or unreadable (a guess would show a false NEW badge)."""
    try:
        return dt.datetime.strptime(s, "%d/%m/%Y").date().isoformat()
    except (TypeError, ValueError):
        return None


def job_board_openings(search, today):
    """Student roles for each group in JOB_SEARCHES. `search(keywords)` returns Reed results (swapped in self-test)."""
    out, seen = [], set()
    for kind, queries in JOB_SEARCHES.items():
        kept = 0
        for keywords in queries:
            try:
                results = search(keywords)
            except Exception as e:   # one failed search shouldn't stop the rest of the feed
                print(f"Reed search {keywords!r} failed: {e}", file=sys.stderr)
                continue
            before = kept
            for r in results:
                title = (r.get("jobTitle") or "").strip()
                firm = (r.get("employerName") or "").strip()
                if not (title and firm and STUDENT_TITLE.search(title)) or EXCLUDED.search(title):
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
    return out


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


def valid_manual(m, today):
    """A manual.json entry needs a firm and a role; dates must be yyyy-MM-dd or empty. Bad ones are logged and skipped."""
    if not isinstance(m, dict) or not str(m.get("firm") or "").strip() or not str(m.get("role") or "").strip():
        print(f"manual.json: skipped an entry without a firm or role: {m!r}", file=sys.stderr)
        return None
    m = dict(m)
    for key in ("closes", "posted"):
        if not m.get(key):
            m[key] = None     # "" means no date; the app reads null as rolling
            continue
        try:
            dt.date.fromisoformat(str(m[key]))
        except ValueError:
            print(f"manual.json: skipped {m['firm']!r}: {key} {m[key]!r} isn't yyyy-mm-dd", file=sys.stderr)
            return None
    if m["closes"] and m["closes"] < today.isoformat():
        return None           # deadline passed
    return m


def build(listings, manual, today, extra=()):
    auto = [(o, l.get("date_posted")) for l in listings if (o := safe_opening(l, today))]
    auto.sort(key=lambda p: p[1] if isinstance(p[1], (int, float)) else 0, reverse=True)
    openings = [o for o, _ in auto[:MAX_ITEMS]]
    still_open = [m for m in (valid_manual(m, today) for m in manual) if m]
    return still_open + openings + list(extra)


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
    got = job_board_openings(search, today)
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
    # Bad entries are skipped, the rest kept.
    broken = [{**base, "company_name": "Good"}, {**base, "company_name": None, "title": None}, {**base, "date_posted": "x"},
              {"active": True, "is_visible": True, "category": "Quant", "locations": ["London, UK"], "title": "No firm"}]
    bad_manual = [{"firm": "Ok", "role": "Spring week", "closes": ""}, {"role": "No firm"}, {"firm": "X", "role": "Y", "closes": "10/01/2027"},
                  {"firm": "", "role": "Empty firm"}, "not an object"]
    out = build(broken, bad_manual, today)
    assert [o["firm"] for o in out] == ["Ok", "Good"], out   # bad date_posted, no title, no firm: skipped
    assert out[0]["closes"] is None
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
    print("self-test OK")


def main():
    if "--self-test" in sys.argv:
        return self_test()
    today = dt.date.today()
    listings = fetch_listings(today)
    manual_path = os.path.join(HERE, "manual.json")
    manual = json.load(open(manual_path)) if os.path.exists(manual_path) else []
    reed_key = os.environ.get("REED_API_KEY")
    extra = job_board_openings(lambda k: reed_search(reed_key, k), today) if reed_key else []
    print(f"Reed: {len(extra)} roles" if reed_key else "Reed: no key set, skipped", file=sys.stderr)
    openings = build(listings, manual, today, extra)
    if not openings:
        # Never overwrite a working feed with an empty one (e.g. the source changed format).
        sys.exit("No openings found; leaving the gist unchanged.")
    content = json.dumps(openings, indent=1, ensure_ascii=False)
    gist_id, token = os.environ.get("GIST_ID"), os.environ.get("GIST_TOKEN")
    if not (gist_id and token):
        print(content)
        print(f"\n{len(openings)} openings (GIST_ID/GIST_TOKEN not set, so nothing uploaded)", file=sys.stderr)
        return
    print(f"Uploaded {len(openings)} openings, HTTP {upload(content, gist_id, token)}")


if __name__ == "__main__":
    main()
