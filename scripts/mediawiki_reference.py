# /// script
# requires-python = ">=3.10"
# dependencies = []
# ///
"""Asks a MediaWiki what it makes of the template cases, and records its answers.

    mediawiki_reference.py API ECHO CASES OUT

API is the wiki's api.php. CASES holds `names/*.wikitext` and
`parameters/*.wikitext`, each one template call. The answers, with the version
of the MediaWiki that gave them, are written to OUT as JSON.

A name case calls a template the wiki does not have. Expanded, it is a link to
the page its name is matched to, and the call as written when its name is no
page's. Its answer is the title of that page in the template namespace, and
null for the call as written or a page of another namespace.

A parameter case calls `echo`, which is asked as ECHO: a template of the wiki
that holds `{{{1}}}` and nothing else. Its answer is what the template gives
back, and null when it gives back `{{{1}}}`, the call having no first
parameter.

The wiki is one that capitalizes a title's first letter, which a wiki can be
set not to. It is asked three times, a second apart, with the library's name,
version and URL as the User-Agent, or with REFERENCE_USER_AGENT.
"""

import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

TEMPLATE_NAMESPACE = "10"
ABSENT = "{{{1}}}"
GIVEN = "given back"


def user_agent():
    """The library, its version and its URL, as mix.exs has them."""
    mix = Path(__file__).parent.parent.joinpath("mix.exs").read_text(encoding="utf8")
    version = re.search(r'@version "(.+)"', mix)[1]
    source = re.search(r'@source_url "(.+)"', mix)[1]
    return f"wikitext_ex/{version} ({source}) Python-urllib/{urllib.request.__version__}"


USER_AGENT = os.environ.get("REFERENCE_USER_AGENT") or user_agent()


def ask(api, **params):
    data = urllib.parse.urlencode({**params, "format": "json", "formatversion": "2"})
    request = urllib.request.Request(
        api, data=data.encode("utf8"), headers={"User-Agent": USER_AGENT}
    )
    with urllib.request.urlopen(request) as response:
        answer = json.load(response)
    if "error" in answer:
        sys.exit(f"{api}: {answer['error']['info']}")
    time.sleep(1)
    return answer


def site(api):
    """The wiki's version and the name of its template namespace."""
    query = ask(api, action="query", meta="siteinfo", siprop="general|namespaces")["query"]
    if query["general"]["case"] != "first-letter":
        sys.exit(f"{api}: the wiki keeps a title's first letter as written")
    return query["general"]["generator"], query["namespaces"][TEMPLATE_NAMESPACE]["name"]


def cases(directory):
    return [
        (path.name, path.read_text(encoding="utf8"))
        for path in sorted(Path(directory).glob("*.wikitext"))
    ]


def expanded(api, calls):
    """What the wiki expands each call to.

    The calls are asked as one text, each on a line of its own after a line
    with its number: a call that does not start its line is expanded with a
    line break before a list or a table.
    """
    text = "".join(f"@{index}@\n{call}\n" for index, call in enumerate(calls))
    wikitext = ask(
        api, action="expandtemplates", prop="wikitext", text=f"{text}@{len(calls)}@"
    )["expandtemplates"]["wikitext"]
    marks = re.split(r"@(\d+)@", wikitext)
    lines = {int(index): line for index, line in zip(marks[1::2], marks[2::2])}
    if sorted(lines) != list(range(len(calls) + 1)):
        sys.exit(f"{api}: {len(lines) - 1} answers for {len(calls)} calls")
    return [on_its_line(lines[index]) for index in range(len(calls))]


def on_its_line(line):
    if len(line) < 2 or line[0] != "\n" or line[-1] != "\n":
        sys.exit(f"{line!r} is no line of its own")
    return line[1:-1]


def title(name, call, answer, namespace):
    link = re.fullmatch(r"\[\[:(.*)\]\]", answer, re.DOTALL)
    if answer == call:
        return None
    if link and link[1].startswith(namespace + ":"):
        return link[1].removeprefix(namespace + ":")
    if link:
        return None
    sys.exit(f"{name}: {call!r} is expanded to {answer!r}: does the wiki have this template?")


def values(api, echo, parameters):
    """What the wiki's echo template gives back for each call."""
    control = [("given", "{{echo|" + GIVEN + "}}"), ("absent", "{{echo}}")]
    given, absent, *values = expanded(
        api, [asked(name, call, echo) for name, call in control + parameters]
    )
    if (given, absent) != (GIVEN, ABSENT):
        sys.exit(f"{echo} gives back {given!r} and {absent!r}: does it hold {ABSENT} alone?")
    return [None if value == ABSENT else value for value in values]


def asked(name, call, echo):
    if not re.match(r"\{\{echo[|}]", call):
        sys.exit(f"{name}: {call!r} does not call echo")
    return "{{" + echo + call.removeprefix("{{echo")


def main():
    api, echo, source, out = sys.argv[1:5]
    version, namespace = site(api)
    names = cases(Path(source) / "names")
    parameters = cases(Path(source) / "parameters")
    titles = expanded(api, [call for _name, call in names])
    reference = {
        "mediawiki": version,
        "names": [
            {"name": name, "input": call, "title": title(name, call, answer, namespace)}
            for (name, call), answer in zip(names, titles)
        ],
        "parameters": [
            {"name": name, "input": call, "value": value}
            for (name, call), value in zip(parameters, values(api, echo, parameters))
        ],
    }
    with open(out, "w", encoding="utf8") as file:
        json.dump(reference, file, indent=2)
        file.write("\n")


if __name__ == "__main__":
    main()
