import json
import os
import re
import shutil
import subprocess
import sys
import unicodedata
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, date, datetime, time, timedelta
from pathlib import Path

GITHUB = "https://github.com"
API = "https://api.github.com"
LOGIN = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,38}")
QUEUE_LIMIT = 20
INBOX_LIMIT = 50
MAX_RESPONSE = 1024 * 1024

WORK_QUERY = """
query Work($assigned: String!, $filed: String!, $pulls: String!, $reviews: String!) {
  assigned: search(query: $assigned, type: ISSUE, first: 20) { ...Issues }
  filed: search(query: $filed, type: ISSUE, first: 20) { ...Issues }
  pulls: search(query: $pulls, type: ISSUE, first: 20) { ...Pulls }
  reviews: search(query: $reviews, type: ISSUE, first: 20) { ...Pulls }
}
fragment Issues on SearchResultItemConnection {
  issueCount
  nodes { ... on Issue { title url number repository { nameWithOwner } } }
}
fragment Pulls on SearchResultItemConnection {
  issueCount
  nodes {
    ... on PullRequest {
      title url number isDraft reviewDecision mergeable mergeStateStatus isInMergeQueue isMergeQueueEnabled
      repository { nameWithOwner }
      commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
    }
  }
}
"""

ACTIVITY_QUERY = """
query Activity {
  viewer {
    login
    contributionsCollection {
      totalCommitContributions
      contributionCalendar {
        totalContributions
        weeks { contributionDays { date contributionCount contributionLevel } }
      }
    }
    repositories(first: 25, orderBy: {field: PUSHED_AT, direction: DESC},
                 affiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER], isArchived: false) {
      nodes { nameWithOwner url isPrivate isFork stargazerCount primaryLanguage { name } }
    }
  }
}
"""

PROJECTS_QUERY = """
query Boards {
  viewer {
    login
    projectsV2(first: 12, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { ...Board } }
    organizations(first: 8) {
      nodes {
        login
        projectsV2(first: 8, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { ...Board } }
      }
    }
  }
}
fragment Board on ProjectV2 {
  title url closed updatedAt
  items(first: 20, archivedStates: [NOT_ARCHIVED]) {
    totalCount
    nodes {
      due: fieldValueByName(name: "Due Date") { ... on ProjectV2ItemFieldDateValue { date } }
      status: fieldValueByName(name: "Status") { ... on ProjectV2ItemFieldSingleSelectValue { name } }
      content {
        ... on Issue { title url closed assignees(first: 10) { nodes { login } } }
        ... on PullRequest { title url closed assignees(first: 10) { nodes { login } } }
        ... on DraftIssue { title assignees(first: 10) { nodes { login } } }
      }
    }
  }
  statusUpdates(first: 1) { nodes { status } }
}
"""

WEEK_QUERY = """
query Weekly($start: DateTime!, $end: DateTime!, $merged: String!, $closed: String!) {
  viewer {
    login
    contributionsCollection(from: $start, to: $end) {
      totalCommitContributions
      totalPullRequestReviewContributions
    }
  }
  merged: search(query: $merged, type: ISSUE, first: 1) { issueCount }
  closed: search(query: $closed, type: ISSUE, first: 1) { issueCount }
}
"""

ISSUE_SEARCH_FIELDS = """
fragment IssueHit on Issue { title url number repository { nameWithOwner } }
fragment PullHit on PullRequest { title url number repository { nameWithOwner } }
"""
REPO_SEARCH_FIELDS = "fragment RepoHit on Repository { nameWithOwner url description }"

SEARCH_QUERY = """
query QuickSearch($repos: String!, $issues: String!, $pulls: String!) {
  viewer { login }
  repos: search(query: $repos, type: REPOSITORY, first: 8) {
    repositoryCount nodes { __typename ...RepoHit }
  }
  issues: search(query: $issues, type: ISSUE, first: 8) {
    issueCount nodes { __typename ...IssueHit }
  }
  pulls: search(query: $pulls, type: ISSUE, first: 8) {
    issueCount nodes { __typename ...PullHit }
  }
}
""" + ISSUE_SEARCH_FIELDS + REPO_SEARCH_FIELDS

REPO_REFERENCE = re.compile(r"([A-Za-z0-9-]{1,39})/([A-Za-z0-9_.-]{1,100})(?:#([1-9][0-9]{0,9}))?")
THREAD_ID = re.compile(r"[1-9][0-9]{0,19}")
INBOX_METHODS = {"read": "PATCH", "done": "DELETE"}
LEVELS = {
    "NONE": 0,
    "FIRST_QUARTILE": 1,
    "SECOND_QUARTILE": 2,
    "THIRD_QUARTILE": 3,
    "FOURTH_QUARTILE": 4,
}


class FetchError(Exception):
    pass


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def gh_token():
    candidates = (shutil.which("gh"), Path.home() / ".local/share/mise/shims/gh")
    for executable in dict.fromkeys(candidates):
        if not executable:
            continue
        try:
            result = subprocess.run(
                [executable, "auth", "token", "--hostname", "github.com"],
                cwd=Path.home(),
                env={**os.environ, "GH_PROMPT_DISABLED": "1"},
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                timeout=5,
                check=True,
            )
        except FileNotFoundError:
            continue
        except (OSError, subprocess.SubprocessError) as error:
            raise FetchError("auth") from error
        token = result.stdout.strip()
        if re.fullmatch(rb"[A-Za-z0-9_.-]{1,1024}", token):
            return token.decode("ascii")
        raise FetchError("auth")
    raise FetchError("missingGh")


def request(token, path, payload=None, *, method=None):
    body = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(
        API + path,
        data=body,
        method=method,
        headers={
            "Accept": "application/vnd.github+json",
            "Authorization": "Bearer " + token,
            "Content-Type": "application/json",
            "User-Agent": "OMX-GitHUD-LFS",
        },
    )
    try:
        with urllib.request.build_opener(NoRedirect()).open(req, timeout=8) as response:
            if method in INBOX_METHODS.values() and response.status in (204, 205):
                return None
            data = response.read(MAX_RESPONSE + 1)
    except urllib.error.HTTPError as error:
        if method == "PATCH" and error.code == 304:
            return None
        if error.code == 429 or error.headers.get("X-RateLimit-Remaining") == "0":
            raise FetchError("rate") from error
        if error.code == 401:
            raise FetchError("auth") from error
        if error.code == 403:
            raise FetchError("access") from error
        raise FetchError("unavailable") from error
    except OSError as error:
        raise FetchError("network") from error
    if len(data) > MAX_RESPONSE:
        raise FetchError("unavailable")
    try:
        return json.loads(data)
    except (ValueError, RecursionError) as error:
        raise FetchError("unavailable") from error


def obj(value):
    return value if isinstance(value, dict) else {}


def array(value, limit):
    return value[:limit] if isinstance(value, list) else []


def integer(value):
    return min(max(0, value), 1_000_000_000) if type(value) is int else 0


def label(value, limit=180):
    if not isinstance(value, str):
        return ""
    return "".join(
        c for c in value[:limit] if unicodedata.category(c) not in {"Cc", "Cf", "Cs", "Zl", "Zp"}
    ).strip()


def github_url(value):
    if not isinstance(value, str) or not re.fullmatch(
        r"https://github\.com/[A-Za-z0-9_./%+~@=-]{1,400}", value
    ):
        return ""
    return value


def graphql(token, query, variables=None):
    reply = obj(request(token, "/graphql", {"query": query, "variables": variables or {}}))
    data = obj(reply.get("data"))
    if not data:
        errors = [label(obj(e).get("message"), 250).lower() for e in array(reply.get("errors"), 20)]
        if any("scope" in e or "resource not accessible" in e for e in errors):
            raise FetchError("access")
        if any("rate limit" in e for e in errors):
            raise FetchError("rate")
        raise FetchError("unavailable")
    return data


def section(rows, count=None, error=""):
    return {"rows": rows, "count": len(rows) if count is None else count, "error": error}


def readiness(item, checks):
    if item.get("isDraft") is True:
        return "draft"
    if item.get("isInMergeQueue") is True:
        return "queued"
    state = item.get("mergeStateStatus")
    review = item.get("reviewDecision")
    if item.get("mergeable") == "CONFLICTING" or state == "DIRTY":
        return "conflicts"
    if checks in ("FAILURE", "ERROR"):
        return "checksFailed"
    if review == "CHANGES_REQUESTED":
        return "changes"
    if state == "BEHIND":
        return "behind"
    if review == "REVIEW_REQUIRED":
        return "review"
    if checks in ("PENDING", "EXPECTED"):
        return "checksPending"
    if state == "BLOCKED":
        return "blocked"
    if state in ("CLEAN", "HAS_HOOKS") and item.get("mergeable") == "MERGEABLE":
        return "readyForQueue" if item.get("isMergeQueueEnabled") is True else "ready"
    return "unknown"


def work(token, login):
    queries = {
        "assigned": f"is:open is:issue assignee:{login} sort:updated-desc",
        "filed": f"is:open is:issue author:{login} sort:updated-desc",
        "pulls": f"is:open is:pr author:{login} sort:updated-desc",
        "reviews": f"is:open is:pr review-requested:{login} sort:updated-desc",
    }
    data = graphql(token, WORK_QUERY, queries)
    result = {}
    for name in queries:
        connection = obj(data.get(name))
        rows = []
        for value in array(connection.get("nodes"), QUEUE_LIMIT):
            item = obj(value)
            url = github_url(item.get("url"))
            if not url:
                continue
            commits = array(obj(item.get("commits")).get("nodes"), 1)
            commit = obj(obj(commits[0]).get("commit")) if commits else {}
            rows.append({
                "title": label(item.get("title")),
                "url": url,
                "number": integer(item.get("number")),
                "detail": label(obj(item.get("repository")).get("nameWithOwner"), 120),
                "draft": item.get("isDraft") is True,
                "review": label(item.get("reviewDecision"), 30),
                "checks": label(obj(commit.get("statusCheckRollup")).get("state"), 20),
                "readiness": readiness(item, obj(commit.get("statusCheckRollup")).get("state"))
                if name in ("pulls", "reviews") else "",
            })
        result[name] = section(rows, integer(connection.get("issueCount")), "" if connection else "unavailable")
    return {"sections": result}


def iso_date(value):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", value):
        return None
    try:
        return date.fromisoformat(value)
    except ValueError:
        return None


def calendar(collection):
    data = obj(collection.get("contributionCalendar"))
    weeks = []
    counts = {}
    for week in array(data.get("weeks"), 54):
        days = []
        for value in array(obj(week).get("contributionDays"), 7):
            day = obj(value)
            raw_date = day.get("date")
            when = iso_date(raw_date)
            if not when or when.year < 2008:
                continue
            count = integer(day.get("contributionCount"))
            counts[when] = count
            days.append({
                "date": raw_date,
                "count": count,
                "row": (when.weekday() + 1) % 7,
                "level": LEVELS.get(label(day.get("contributionLevel"), 20), 0),
            })
        weeks.append(days)
    if not counts:
        return None
    streak = longest = run = 0
    previous = None
    for when, count in sorted(counts.items()):
        if count:
            run = run + 1 if previous and when - previous == timedelta(days=1) else 1
            longest = max(longest, run)
            previous = when
    end = max(counts)
    if not counts[end]:
        end -= timedelta(days=1)
    while counts.get(end, 0):
        streak += 1
        end -= timedelta(days=1)
    return {
        "weeks": weeks,
        "total": integer(data.get("totalContributions")),
        "commits": integer(collection.get("totalCommitContributions")),
        "streak": streak,
        "longest": longest,
    }


def viewer(data, login):
    account = obj(data.get("viewer"))
    current = account.get("login")
    if not isinstance(current, str) or not LOGIN.fullmatch(current):
        raise FetchError("unavailable")
    if current.casefold() != login.casefold():
        raise FetchError("accountChanged")
    return account


def activity(token, login):
    account = viewer(graphql(token, ACTIVITY_QUERY), login)
    repos = obj(account.get("repositories"))
    rows = []
    for value in array(repos.get("nodes"), 25):
        repo = obj(value)
        url = github_url(repo.get("url"))
        if url:
            rows.append({
                "title": label(repo.get("nameWithOwner"), 120),
                "url": url,
                "detail": label(obj(repo.get("primaryLanguage")).get("name"), 30),
                "stars": integer(repo.get("stargazerCount")),
                "private": repo.get("isPrivate") is True,
                "fork": repo.get("isFork") is True,
            })
    return {
        "calendar": calendar(obj(account.get("contributionsCollection"))),
        "sections": {"repos": section(rows, error="" if repos else "unavailable")},
    }


def timestamp(value):
    if not isinstance(value, str) or not re.fullmatch(
        r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z", value
    ):
        return ""
    try:
        datetime.fromisoformat(value)
    except ValueError:
        return ""
    return value


def projects(token, login):
    account = viewer(graphql(token, PROJECTS_QUERY), login)
    owners = [account, *(obj(org) for org in array(obj(account.get("organizations")).get("nodes"), 8))]
    boards = {}
    overdue = {}
    today = date.today()
    for owner in owners:
        for value in array(obj(owner.get("projectsV2")).get("nodes"), 12):
            board = obj(value)
            url = github_url(board.get("url"))
            if url and board.get("closed") is False:
                updates = array(obj(board.get("statusUpdates")).get("nodes"), 1)
                for card in array(obj(board.get("items")).get("nodes"), 20):
                    item = obj(card)
                    due_raw = obj(item.get("due")).get("date")
                    due = iso_date(due_raw)
                    content = obj(item.get("content"))
                    status = label(obj(item.get("status")).get("name"), 40)
                    assignees = array(obj(content.get("assignees")).get("nodes"), 10)
                    if (
                        not due
                        or due >= today
                        or content.get("closed") is True
                        or status.casefold() in ("done", "complete", "completed", "closed")
                        or not any(
                            label(obj(user).get("login"), 39).casefold() == login.casefold()
                            for user in assignees
                        )
                    ):
                        continue
                    title = label(content.get("title"))
                    item_url = github_url(content.get("url")) or url
                    key = (item_url, title)
                    if key not in overdue or due_raw < overdue[key]["due"]:
                        overdue[key] = {
                            "title": title,
                            "url": item_url,
                            "due": due_raw,
                            "detail": label(board.get("title")),
                            "attention": ["overdue"],
                        }
                boards[url] = {
                    "title": label(board.get("title")),
                    "detail": label(owner.get("login"), 39),
                    "url": url,
                    "items": integer(obj(board.get("items")).get("totalCount")),
                    "updated": timestamp(board.get("updatedAt")),
                    "status": label(obj(updates[0]).get("status"), 30) if updates else "",
                }
    rows = sorted(boards.values(), key=lambda item: item["updated"], reverse=True)[:20]
    error = "access" if not rows and not isinstance(account.get("projectsV2"), dict) else ""
    return {
        "sections": {"projects": section(rows, error=error)},
        "overdue": sorted(overdue.values(), key=lambda row: row["due"])[:20],
    }


def notification_url(value):
    match = re.fullmatch(
        r"https://api\.github\.com/repos/([A-Za-z0-9_-]+/[A-Za-z0-9_.-]+)"
        r"/(issues|pulls|discussions)/(\d+)",
        label(value, 400),
    )
    if not match:
        return GITHUB + "/notifications"
    repo, kind, number = match.groups()
    return github_url(f"{GITHUB}/{repo}/{'pull' if kind == 'pulls' else kind}/{number}") or GITHUB + "/notifications"


def inbox(token, login):
    data = request(token, "/notifications?all=true&is_done=false&per_page=50")
    if not isinstance(data, list):
        raise FetchError("unavailable")
    rows = []
    for value in array(data, INBOX_LIMIT):
        thread = obj(value)
        identifier = thread.get("id")
        if type(identifier) is int:
            identifier = str(identifier)
        if not isinstance(identifier, str) or not THREAD_ID.fullmatch(identifier):
            continue
        subject = obj(thread.get("subject"))
        rows.append({
            "id": identifier,
            "unread": thread.get("unread") is True,
            "title": label(subject.get("title")),
            "detail": label(obj(thread.get("repository")).get("full_name"), 120),
            "reason": label(thread.get("reason"), 30),
            "url": notification_url(subject.get("url")),
        })
    return {
        "sections": {
            "inbox": {
                **section(rows),
                "unread": sum(row["unread"] for row in rows),
                "capped": len(data) >= INBOX_LIMIT,
            }
        }
    }


def active_login(token):
    login = obj(request(token, "/user")).get("login")
    if not isinstance(login, str) or not LOGIN.fullmatch(login):
        raise FetchError("auth")
    return login


def triage(token, login, action, identifier):
    if action not in INBOX_METHODS or not THREAD_ID.fullmatch(identifier):
        raise FetchError("unavailable")
    if active_login(token).casefold() != login.casefold():
        raise FetchError("accountChanged")
    request(token, "/notifications/threads/" + identifier, method=INBOX_METHODS[action])
    return {"login": login, "action": action, "id": identifier}


def weekly(token, login):
    now = datetime.now().astimezone()
    start_day = now.date() - timedelta(days=now.weekday())
    start = datetime.combine(start_day, time.min).astimezone(UTC).isoformat(timespec="seconds")
    end = now.astimezone(UTC).isoformat(timespec="seconds")
    recent = f"{start}..{end}"
    data = graphql(
        token,
        WEEK_QUERY,
        {
            "start": start,
            "end": end,
            "merged": f"is:pr is:merged author:{login} merged:{recent}",
            "closed": f"is:issue is:closed author:{login} closed:{recent}",
        },
    )
    contribution = obj(viewer(data, login).get("contributionsCollection"))
    values = {
        "commits": contribution.get("totalCommitContributions"),
        "reviews": contribution.get("totalPullRequestReviewContributions"),
        "merged": obj(data.get("merged")).get("issueCount"),
        "closed": obj(data.get("closed")).get("issueCount"),
    }
    return {
        "sections": {},
        "weekly": {
            "start": start_day.isoformat(),
            **{key: integer(value) for key, value in values.items() if type(value) is int},
        },
    }


def search(token, login, term):
    if len(term) > 120 or not (term := label(term, 120)):
        raise FetchError("unavailable")
    direct = REPO_REFERENCE.fullmatch(term)
    if direct:
        owner, repository, number = direct.groups()
        variables = {"owner": owner, "repo": repository}
        if number:
            if int(number) > 2_147_483_647:
                return section([])
            variables["number"] = int(number)
            query = """
              query DirectItem($owner: String!, $repo: String!, $number: Int!) {
                viewer { login }
                repository(owner: $owner, name: $repo) {
                  result: issueOrPullRequest(number: $number) { __typename ...IssueHit ...PullHit }
                }
              }
            """
        else:
            query = """
              query DirectRepo($owner: String!, $repo: String!) {
                viewer { login }
                result: repository(owner: $owner, name: $repo) { __typename ...RepoHit }
              }
            """
        fields = ISSUE_SEARCH_FIELDS if number else REPO_SEARCH_FIELDS
        data = graphql(token, query + fields, variables)
        viewer(data, login)
        result = obj(data.get("repository")).get("result") if number else data.get("result")
        row = search_row(obj(result))
        return section([row] if row else [])

    data = graphql(
        token,
        SEARCH_QUERY,
        {
            "repos": "in:name " + term,
            "issues": f"in:title {term} is:issue",
            "pulls": f"in:title {term} is:pr",
        },
    )
    viewer(data, login)
    rows = []
    count = 0
    for key in ("repos", "issues", "pulls"):
        connection = obj(data.get(key))
        count += integer(connection.get("repositoryCount" if key == "repos" else "issueCount"))
        rows.extend(row for value in array(connection.get("nodes"), 8) if (row := search_row(obj(value))))
    if not any(isinstance(data.get(key), dict) for key in ("repos", "issues", "pulls")):
        raise FetchError("unavailable")
    return section(rows, count)


def search_row(item):
    url = github_url(item.get("url"))
    kind = item.get("__typename")
    if not url or kind not in ("Repository", "Issue", "PullRequest"):
        return None
    return {
        "url": url,
        "kind": kind,
        "title": label(item.get("nameWithOwner") if kind == "Repository" else item.get("title")),
        "detail": label(
            item.get("description") if kind == "Repository" else obj(item.get("repository")).get("nameWithOwner")
        ),
        "number": integer(item.get("number")),
    }


def attention(sections, overdue):
    rows = {}
    for source in ("pulls", "reviews"):
        for row in sections[source]["rows"]:
            reasons = []
            if source == "reviews":
                reasons.append("review")
            elif row.get("checks") in ("FAILURE", "ERROR"):
                reasons.append("ci")
            if source == "pulls" and row.get("review") == "CHANGES_REQUESTED":
                reasons.append("changes")
            if reasons:
                previous = rows.get(row["url"])
                rows[row["url"]] = {**row, "attention": [*(previous["attention"] if previous else []), *reasons]}
    extra = []
    for row in overdue:
        existing = rows.get(row["url"])
        if existing:
            existing["attention"].append("overdue")
            existing["due"] = row["due"]
        else:
            extra.append(row)
    return section([*rows.values(), *extra])


def fetch():
    token = gh_token()
    login = active_login(token)
    report = {"login": login, "sections": {}}
    jobs = {
        work: ("assigned", "filed", "pulls", "reviews"),
        activity: ("repos",),
        projects: ("projects",),
        inbox: ("inbox",),
        weekly: (),
    }
    with ThreadPoolExecutor(max_workers=len(jobs)) as pool:
        pending = {pool.submit(job, token, login): names for job, names in jobs.items()}
        for future, names in pending.items():
            try:
                update = future.result()
            except FetchError as error:
                report["sections"].update({name: section([], error=str(error)) for name in names})
                if names == ("repos",):
                    report["calendarError"] = str(error)
                if not names:
                    report["weeklyError"] = str(error)
            else:
                report["sections"].update(update.pop("sections"))
                report.update(update)
    report["sections"]["attention"] = attention(report["sections"], report.pop("overdue", []))
    return report


def dispatch(args):
    if not args:
        return fetch()
    if len(args) not in (3, 4) or not LOGIN.fullmatch(args[1]):
        raise FetchError("unavailable")
    kind, login, *values = args
    if kind == "search" and len(values) == 1:
        result = search(gh_token(), login, values[0])
        return {"login": login, "result": result}
    if kind == "triage" and len(values) == 2:
        return triage(gh_token(), login, *values)
    raise FetchError("unavailable")


if __name__ == "__main__":
    try:
        result = dispatch(sys.argv[1:])
    except FetchError as error:
        result = {"error": str(error)}
    print(json.dumps(result))
