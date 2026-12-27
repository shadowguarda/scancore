// Makes the trial's calls to the host on this computer, to tell a fault of
// the cut-down host from one of the phone.
//   node check-host.js <java> <folder of jars.sh> <port> [java options…]
const { spawn } = require("child_process"), fs = require("fs"), os = require("os"), path = require("path"), readline = require("readline");
const [, , java, parts, port, ...options] = process.argv;
const site = spawn(process.execPath, [path.join(__dirname, "fixtures.js"), port], { stdio: ["ignore", "inherit", "inherit"] });
const root = fs.mkdtempSync(path.join(os.tmpdir(), "host-"));
const jars = path.join(parts, "jars"), extension = path.join(parts, "extension");
const host = spawn(java, [...options, `-Dscancore.testext.base=http://fixture.test:${port}`,
  "-cp", [path.join(jars, "trial.jar"), path.join(jars, "*")].join(path.delimiter), "com.mediumdev.scancore.host.desktop.MainKt",
  "--root", root, "--app-version", "trial"], { env: { ...process.env, SCANCORE_HOST_TEST_LOOPBACK: "1" }, stdio: ["pipe", "pipe", "inherit"] });
const waiting = new Map();
let next = 1, failed = 0;
readline.createInterface({ input: host.stdout }).on("line", text => {
  const answer = JSON.parse(text);
  waiting.get(answer.id)?.(answer);
});
const call = (method, params = {}) => new Promise(resolve => {
  const id = next++, begun = Date.now();
  const show = answer => {
    clearTimeout(timer);
    const good = !answer.error;
    // The one call that needs the JavaScript engine, which is left out.
    if (good !== (method !== "details")) failed++;
    console.log(method.padEnd(12), String(Date.now() - begun).padStart(6), "ms", JSON.stringify(answer.error ?? answer.result).slice(0, 200));
    resolve(answer);
  };
  const timer = setTimeout(() => show({ error: { message: "no answer" } }), 90000);
  waiting.set(id, show);
  host.stdin.write(JSON.stringify({ id, method, params }) + "\n");
});
host.on("exit", code => { site.kill(); process.exit(failed || code ? 1 : 0); });
(async () => {
  await call("hello");
  const signer = fs.readFileSync(path.join(extension, "signer.txt"), "utf8").trim();
  for (const [kind, pkg] of [["jar", "com.mediumdev.scancore.testext.jar"], ["apk", "com.mediumdev.scancore.testext"]]) {
    const params = { pkg, apk: path.resolve(extension, `testext.${kind}`), signer };
    params.source = (await call("load", params)).result?.[0]?.id;
    for (const [method, more] of [["popular", { page: 1 }], ["latest", { page: 1 }], ["search", { page: 1, query: "Two" }],
      ["chapters", { url: "/series/1" }], ["pages", { url: "/chapter/2" }], ["preferences", {}], ["details", { url: "/series/1" }]]) {
      await call(method, { ...params, ...more });
    }
  }
  await call("shutdown");
  setTimeout(() => host.kill(), 8000).unref();
})();
