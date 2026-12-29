#!/usr/bin/env python3
"""Fetches the talents of the top 100 Warcraft Logs rankings and writes ../Data.lua.

World of Warcraft addons cannot use the internet, so this runs outside the game.
Only the Python standard library is needed. See README.md, or run with --help.
"""
import argparse
import base64
import collections
import getpass
import json
import os
import pathlib
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

TOKEN_URL = "https://www.warcraftlogs.com/oauth/token"
API_URL = "https://www.warcraftlogs.com/api/v2/client"
USER_AGENT = "talent-fetcher/1.0"

ADDON_DIR = pathlib.Path(__file__).resolve().parent.parent
CONFIG_DIR = pathlib.Path(os.environ.get("APPDATA") or pathlib.Path.home()) / "BloomTalents"
CREDENTIALS = CONFIG_DIR / "credentials.json"
CACHE = CONFIG_DIR / "cache.json"
PENDING = CONFIG_DIR / "pending.json"  # rankings of a spec that is not finished yet
ZIP = CONFIG_DIR / "BloomTalents.zip"
ADDON_FILES = ("Core.lua", "LoadoutEx.lua", "Summary.lua", "UI.lua")

# Raid boards by Warcraft Logs difficulty ID, in the order that the addon lists them.
RAID_BOARDS = (("mythic", "Mythic raid", 5), ("heroic", "Heroic raid", 4), ("normal", "Normal raid", 3))

TOP_N = 100
BUILDS_PER_SOURCE = 8
MAX_AGE_DAYS = 45
CACHE_FORMAT = 2
FRESH_HOURS = 20  # --cloud leaves specs alone that are newer than this

# specID: (class, spec, metric), with names as Warcraft Logs spells them.
SPECS = {
    250: ("DeathKnight", "Blood", "dps"), 251: ("DeathKnight", "Frost", "dps"),
    252: ("DeathKnight", "Unholy", "dps"),
    577: ("DemonHunter", "Havoc", "dps"), 581: ("DemonHunter", "Vengeance", "dps"),
    1480: ("DemonHunter", "Devourer", "dps"),
    102: ("Druid", "Balance", "dps"), 103: ("Druid", "Feral", "dps"),
    104: ("Druid", "Guardian", "dps"), 105: ("Druid", "Restoration", "hps"),
    1467: ("Evoker", "Devastation", "dps"), 1468: ("Evoker", "Preservation", "hps"),
    1473: ("Evoker", "Augmentation", "dps"),
    253: ("Hunter", "BeastMastery", "dps"), 254: ("Hunter", "Marksmanship", "dps"),
    255: ("Hunter", "Survival", "dps"),
    62: ("Mage", "Arcane", "dps"), 63: ("Mage", "Fire", "dps"), 64: ("Mage", "Frost", "dps"),
    268: ("Monk", "Brewmaster", "dps"), 269: ("Monk", "Windwalker", "dps"),
    270: ("Monk", "Mistweaver", "hps"),
    65: ("Paladin", "Holy", "hps"), 66: ("Paladin", "Protection", "dps"),
    70: ("Paladin", "Retribution", "dps"),
    256: ("Priest", "Discipline", "hps"), 257: ("Priest", "Holy", "hps"),
    258: ("Priest", "Shadow", "dps"),
    259: ("Rogue", "Assassination", "dps"), 260: ("Rogue", "Outlaw", "dps"),
    261: ("Rogue", "Subtlety", "dps"),
    262: ("Shaman", "Elemental", "dps"), 263: ("Shaman", "Enhancement", "dps"),
    264: ("Shaman", "Restoration", "hps"),
    265: ("Warlock", "Affliction", "dps"), 266: ("Warlock", "Demonology", "dps"),
    267: ("Warlock", "Destruction", "dps"),
    71: ("Warrior", "Arms", "dps"), 72: ("Warrior", "Fury", "dps"),
    73: ("Warrior", "Protection", "dps"),
}

TANKS = {250, 581, 104, 268, 66, 73}
DPS = [i for i, (_, _, metric) in SPECS.items() if metric == "dps" and i not in TANKS]


class UpdateError(Exception):
    """A problem to show to the user without a traceback."""


class LimitReached(UpdateError):
    """The hourly API limit is used up. What was fetched so far is kept."""


# --------------------------------------------------------------------------- API

def http(url, body, headers):
    request = urllib.request.Request(url, data=body, headers={"User-Agent": USER_AGENT, **headers})
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.load(response)


class Client:
    def __init__(self, client_id, client_secret):
        basic = base64.b64encode(f"{client_id}:{client_secret}".encode()).decode()
        try:
            answer = http(TOKEN_URL, b"grant_type=client_credentials", {
                "Authorization": "Basic " + basic,
                "Content-Type": "application/x-www-form-urlencoded",
            })
        except urllib.error.HTTPError as error:
            if error.code in (400, 401):
                raise UpdateError("Warcraft Logs rejected the client ID/secret. "
                                  "Run again with --login to enter them again.") from None
            raise UpdateError(f"Warcraft Logs login failed (HTTP {error.code}).") from None
        self.token = answer["access_token"]

    def query(self, text, variables=None):
        """Returns (data, errors). Some fields may be null when errors is not empty."""
        body = json.dumps({"query": text, "variables": variables or {}}).encode()
        headers = {"Authorization": "Bearer " + self.token, "Content-Type": "application/json"}
        for attempt in range(3):
            try:
                answer = http(API_URL, body, headers)
            except urllib.error.HTTPError as error:
                if error.code == 429:
                    raise LimitReached("too many requests") from None
                if error.code < 500 or attempt == 2:
                    raise UpdateError(f"Warcraft Logs answered HTTP {error.code}.") from None
            except (urllib.error.URLError, TimeoutError) as error:
                if attempt == 2:
                    raise UpdateError(f"Could not reach Warcraft Logs: {error}") from None
            else:
                errors = [e.get("message", "?") for e in answer.get("errors") or []]
                # Besides the points that rateLimitData shows, there is a limit on "database
                # points". It answers with this message, and null for the rankings.
                if any("points remaining" in e.lower() for e in errors):
                    raise LimitReached(errors[0])
                if not answer.get("data"):
                    raise UpdateError("Warcraft Logs: " + ("; ".join(errors) or "empty answer"))
                return answer["data"], errors
            time.sleep(5 * (attempt + 1))


# -------------------------------------------------------------- What to look at

def list_zones(client):
    data, _ = client.query("""{ worldData { expansions { id name zones {
        id name frozen difficulties { id name } encounters { id name } } } } }""")
    newest = max(data["worldData"]["expansions"], key=lambda e: e["id"])
    return [z for z in newest["zones"] or [] if z and z.get("encounters")]


def difficulty_ids(zone):
    return {d["id"] for d in zone.get("difficulties") or [] if d}


def pick_raids(zones, forced):
    """Every raid of the current tier."""
    if forced:
        raids = [z for z in zones if z["id"] == forced]
        if not raids:
            raise UpdateError(f"Zone {forced} is not in the current expansion. See --list-zones.")
        return raids
    # "Complete Raid" zones rank full clears and have no bosses.
    raids = [z for z in sorted(zones, key=lambda z: -z["id"])
             if not z["frozen"] and {3, 4, 5} <= difficulty_ids(z)
             and not re.search(r"\b(ptr|beta)\b|complete raid", z["name"], re.I)]
    if not raids:
        raise UpdateError("Found no current raid. See --list-zones.")
    return raids


# -------------------------------------------------------------------- Rankings

def talent_set(row):
    """{talentID: points} of a ranking row. Empty if the row has no talents."""
    result = {}
    for talent in row.get("talents") or []:
        talent_id, points = talent.get("talentID"), talent.get("points", 1)
        if talent_id and points:
            result[int(talent_id)] = result.get(int(talent_id), 0) + int(points)
    return result


def fetch_rankings(client, encounter_id, difficulty, spec_id):
    class_name, spec_name, metric = SPECS[spec_id]
    data, errors = client.query("""
        query($e:Int!,$c:String!,$s:String!,$d:Int!,$m:CharacterRankingMetricType){
          worldData{encounter(id:$e){characterRankings(className:$c,specName:$s,
            difficulty:$d,metric:$m,page:1,includeCombatantInfo:true)}}}""",
        {"e": encounter_id, "c": class_name, "s": spec_name, "d": difficulty,
         "m": metric})
    result = (data["worldData"]["encounter"] or {}).get("characterRankings")
    # Never take a refusal for a boss without rankings.
    if not isinstance(result, dict) or "rankings" not in result:
        reason = (result or {}).get("error") or "; ".join(errors) or "no answer"
        raise UpdateError(f"No rankings for {spec_name} {class_name}: {reason}")
    players = []
    for row in (result.get("rankings") or [])[:TOP_N]:
        talents = talent_set(row)
        if talents:
            players.append(talents)
    return players


def count_builds(players):
    """[(talents, how many players)], most used first."""
    counts = collections.Counter(tuple(sorted(p.items())) for p in players)
    return [(dict(build), count) for build, count in counts.most_common(BUILDS_PER_SOURCE)]


# --------------------------------------------------------------------- Sources

def make_source(key, group, name, players):
    totals = collections.defaultdict(lambda: [0, 0])
    for player in players:
        for talent_id, points in player.items():
            totals[talent_id][0] += 1
            totals[talent_id][1] += points
    order = sorted(totals)
    return {
        "key": key, "group": group, "name": name, "sample": len(players),
        "talents": [[i, *totals[i]] for i in order],
        # A build is one digit per talent above: the points in it. The addon turns
        # that into the game's import string, which saves an API call per build.
        "builds": [["".join(str(min(build.get(i, 0), 9)) for i in order), count]
                   for build, count in count_builds(players)],
    }


def load_pending(spec_id):
    pending = load_json(PENDING)
    if pending.get("spec") == spec_id and time.time() - pending["started"] < FRESH_HOURS * 3600:
        return pending
    return {"spec": spec_id, "started": time.time(), "boards": {}}


def fetch_spec(client, spec_id, bosses):
    """All sources of a spec. If the limit is hit, the next run continues from there."""
    pending = load_pending(spec_id)
    fetched = pending["boards"]
    try:
        for key, label, difficulty in RAID_BOARDS:
            for encounter in bosses:
                source_key = f"{key}:{encounter['id']}"
                if source_key not in fetched:
                    players = fetch_rankings(client, encounter["id"], difficulty, spec_id)
                    fetched[source_key] = [sorted(p.items()) for p in players]
                    print(f"    {label}: {encounter['name']} - {len(players)} players")
    except UpdateError:
        write_file(PENDING, json.dumps(pending))
        raise

    sources = []
    for key, label, _ in RAID_BOARDS:
        singles = [(f"{key}:{e['id']}", e["name"], [dict(p) for p in fetched[f"{key}:{e['id']}"]])
                   for e in bosses]
        singles = [single for single in singles if single[2]]
        if singles:
            everyone = [player for single in singles for player in single[2]]
            for source_key, name, players in [(f"{key}:all", "All bosses", everyone)] + singles:
                sources.append(make_source(source_key, label, name, players))
    PENDING.unlink(missing_ok=True)
    return sources


# ---------------------------------------------------------------------- Output

def plain(text):
    return re.sub(r"[\s'\-]", "", text or "").lower()


def lua_string(text):
    text = str(text).replace("\\", "\\\\").replace('"', '\\"')
    return '"' + re.sub(r"[\r\n]", " ", text) + '"'


def render(cache):
    out = ["-- Written by updater/update.py. Do not edit: the next update replaces it.",
           "BloomTalentsData = {"]
    for spec_id, spec in sorted(cache.items(), key=lambda i: int(i[0])):
        out.append(f"[{int(spec_id)}]={{updated={int(spec['updated'])},sources={{")
        for s in spec["sources"]:
            talents = ";".join(f"{i}:{n}:{p}" for i, n, p in s["talents"])
            builds = ",".join(f"{{{lua_string(c)},{int(n)}}}" for c, n in s["builds"])
            out.append(f"{{key={lua_string(s['key'])},group={lua_string(s['group'])},"
                       f"name={lua_string(s['name'])},sample={int(s['sample'])},"
                       f"talents={lua_string(talents)},builds={{{builds}}}}},")
        out.append("}},")
    out.append("}")
    return "\n".join(out) + "\n"


def write_zip(cache, version):
    """The addon with its data, without the updater, and the release.json that addon
    managers read. People who install it need no key, and it never uses the API."""
    data = render(cache) + "-- Tells the addon that this copy has no updater.\nBloomTalentsShared = true\n"
    toc = (ADDON_DIR / "BloomTalents.toc").read_text(encoding="utf-8")
    toc = re.sub(r"(?m)^## Version: .*$", f"## Version: {version}", toc)
    interfaces = re.findall(r"\d+", re.search(r"(?m)^## Interface: (.*)$", toc).group(1))
    ZIP.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(ZIP, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("BloomTalents/BloomTalents.toc", toc)
        for name in ADDON_FILES:
            archive.write(ADDON_DIR / name, "BloomTalents/" + name)
        archive.writestr("BloomTalents/Data.lua", data)
    write_file(ZIP.with_name("release.json"), json.dumps({"releases": [{
        "name": "BloomTalents", "version": version, "filename": ZIP.name, "nolib": False,
        "metadata": [{"flavor": "mainline", "interface": int(i)} for i in interfaces]}]}))


def write_file(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(text, encoding="utf-8", newline="\n")
    os.replace(temporary, path)


# ----------------------------------------------------------------------- Input

def load_json(path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def get_credentials(force):
    saved = load_json(CREDENTIALS)
    client_id = os.environ.get("WCL_CLIENT_ID") or saved.get("client_id")
    secret = os.environ.get("WCL_CLIENT_SECRET") or saved.get("client_secret")
    if client_id and secret and not force:
        return client_id, secret
    print("A free Warcraft Logs API client is needed (one time only):\n"
          "  1. Open https://www.warcraftlogs.com/api/clients/ and log in.\n"
          "  2. Create Client. Any name; redirect URL http://localhost; leave 'Public Client' off.\n"
          "  3. Paste the two values here. The secret stays hidden while you paste.\n")
    client_id = input("Client ID: ").strip()
    secret = getpass.getpass("Client secret: ").strip()
    if not client_id or not secret:
        raise UpdateError("Both values are needed.")
    return client_id, secret


def seen_specs():
    """Specs that the addon saw you play, from its saved variables."""
    found = set()
    account_root = ADDON_DIR.parent.parent.parent / "WTF" / "Account"
    for path in account_root.glob("*/SavedVariables/BloomTalents.lua"):
        text = path.read_text(encoding="utf-8", errors="replace")
        for match in re.finditer(r'\["seenSpecs"\]\s*=\s*"([\d,]*)"', text):
            found.update(int(n) for n in match.group(1).split(",") if n)
    return sorted(found & SPECS.keys())


def label_of(spec_id):
    return f"{SPECS[spec_id][1]} {SPECS[spec_id][0]}"


def parse_specs(text):
    """'frost mage, holy paladin' or '64,65' or 'mage' to spec IDs."""
    result = []
    for part in filter(None, (p.strip() for p in text.split(","))):
        wanted = plain(part)
        if wanted == "all":
            return list(SPECS)
        if wanted == "dps":
            result += DPS
            continue
        matches = [i for i, (c, s, _) in SPECS.items()
                   if wanted in (str(i), plain(s + c), plain(c + s), plain(c))]
        matches = matches or [i for i, (_, s, _) in SPECS.items() if wanted == plain(s)]
        if not matches:
            raise UpdateError(f"Unknown spec: {part!r}. Example: frost mage, holy paladin")
        result += matches
    return list(dict.fromkeys(result))


def choose_specs(argument):
    if argument:
        return parse_specs(argument)
    seen = seen_specs()
    if seen:
        print("Updating the specs you play: " + ", ".join(map(label_of, seen)))
        return seen
    return parse_specs(input("Which specs? (example: frost mage, holy paladin): "))


# ------------------------------------------------------------------------ Main

def main():
    parser = argparse.ArgumentParser(description="Update BloomTalents with Warcraft Logs top 100 talents.")
    parser.add_argument("--specs", help="for example 'frost mage, holy paladin', 'mage', 'dps' or 'all'")
    parser.add_argument("--cloud", action="store_true",
                        help="for the scheduled job: only specs with old data")
    parser.add_argument("--zip", metavar="VERSION",
                        help="pack the addon and its data to share, without using the API")
    parser.add_argument("--login", action="store_true", help="enter the API client again")
    parser.add_argument("--list-zones", action="store_true", help="show the zone IDs and stop")
    parser.add_argument("--raid-zone", type=int, help="use this raid zone ID")
    options = parser.parse_args()

    cache = {k: v for k, v in load_json(CACHE).items()
             if v.get("format") == CACHE_FORMAT and time.time() - v["updated"] < MAX_AGE_DAYS * 86400}
    if options.zip:
        if not cache:
            raise UpdateError("There is no data to pack yet.")
        write_zip(cache, options.zip)
        print(f"Packed {len(cache)} specs: {ZIP}")
        return

    specs = None
    if options.cloud:
        def updated_at(spec_id):
            return cache.get(str(spec_id), {}).get("updated", 0)
        specs = [i for i in parse_specs(options.specs or "all")
                 if time.time() - updated_at(i) > FRESH_HOURS * 3600]
        specs.sort(key=updated_at)
        if not specs:
            print("All data is fresh. Nothing to fetch.")
            return

    client_id, secret = get_credentials(options.login)
    client = Client(client_id, secret)
    if not os.environ.get("WCL_CLIENT_SECRET"):
        write_file(CREDENTIALS, json.dumps({"client_id": client_id, "client_secret": secret}))

    zones = list_zones(client)
    if options.list_zones:
        for zone in zones:
            print(f"{zone['id']:>5}  {zone['name']}{'  (frozen)' if zone['frozen'] else ''}")
        return

    specs = specs or choose_specs(options.specs)
    if not specs:
        raise UpdateError("No spec chosen.")
    raids = pick_raids(zones, options.raid_zone)
    bosses = [boss for raid in raids for boss in raid["encounters"]]
    print("Using: " + ", ".join(raid["name"] for raid in raids))
    unfinished = load_json(PENDING).get("spec")
    specs.sort(key=lambda i: i != unfinished)  # finish that one first

    updated = 0
    for number, spec_id in enumerate(specs, 1):
        print(f"[{number}/{len(specs)}] {label_of(spec_id)}")
        try:
            sources = fetch_spec(client, spec_id, bosses)
        except LimitReached:
            print("The hourly Warcraft Logs API limit is used up. Run this again in up to an hour: "
                  "it continues where it stopped.")
            break
        if not sources:
            print("    No rankings with talents found, so this spec was not changed.")
            continue
        cache[str(spec_id)] = {"format": CACHE_FORMAT, "updated": int(time.time()), "sources": sources}
        updated += 1
        # Save after each spec, so that an error later loses nothing.
        write_file(CACHE, json.dumps(cache))
        write_file(ADDON_DIR / "Data.lua", render(cache))
    print(f"\n{updated} of {len(specs)} specs updated.")
    if updated and not options.cloud:
        print("Type /reload in the game to see the new data.")


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(errors="replace")
    try:
        main()
    except UpdateError as problem:
        sys.exit(f"\nError: {problem}")
    except (KeyboardInterrupt, EOFError):
        sys.exit("\nStopped.")
