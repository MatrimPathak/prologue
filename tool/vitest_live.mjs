// Tells tool/test_all.py each case as it starts and ends.
export default class Live {
  say(test, more) {
    const groups = [];
    for (let p = test.parent; p?.type === "suite"; p = p.parent) groups.unshift(p.name);
    const line = { id: test.id, file: test.module.moduleId, groups, name: test.name, ...more };
    process.stdout.write(`@@live ${JSON.stringify(line)}\n`);
  }
  onTestCaseReady(test) {
    this.say(test, {});
  }
  onTestCaseResult(test) {
    const { state, errors } = test.result();
    this.say(test, {
      result: state === "pending" ? "skipped" : state,
      ms: test.diagnostic()?.duration,
      error: errors?.map((e) => e.message).join("\n"),
    });
  }
}
