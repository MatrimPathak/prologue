# Working on Prologue

Status and history: `PROJECT_STATUS.md`. Nothing is committed, pushed, merged or installed unless the user asks.

## Tests: every change, every time

1. Change the code.
2. Add or change tests for what you touched, in a group that names the scenario:
   `Works`, `Wrong input`, `Nothing there`, `Offline and errors`, `Edge case`, `Past bug`.
   A fixed bug always gets a `Past bug` test that fails without the fix.
3. Before any run, open the live page beside the chat: `python3 tool/test_live.py`, http://localhost:8790
   (`tests-live` in `.claude/launch.json`). The user watches each test start, pass or fail there.
   Then run the whole set once: `python3 tool/test_all.py`.
   While writing, run only the files you are working on, with
   `python3 tool/test_all.py --only test/...`. Never run plain `flutter test`:
   the user can't see it.
4. All of it must pass. Never delete, skip or loosen a case to get there.
5. Update the tracker after every run, and before asking to merge or install, and give the user its link:
   "Chapter and Prologue tests", https://claude.ai/artifact/Tekr7G8kjBKjsKqGQZKc9W
   (slug `d7d32568-e3c7-449d-9250-f46dfbdc0bc9`). It covers both apps, so build the page from
   Chapter's repository: `python3 tool/test_all.py --with <prologue>/build/test-report/results.json`,
   then replace `index.html` with `app/build/test-report/tracker.html`.

A new test folder needs a line in `tool/test_all.json`, which names the feature each file is about.

Not covered by the set, so check by hand on a phone: real playback and its notification,
Google sign-in, live sync with Chapter, and Android's permission questions.
