import fs from "node:fs";
const src = fs.readFileSync(process.argv[2], "utf8").replace("export default", "const worker =");
const build = new Function(src + "\nreturn buildUpstreamBody;")();
let fail = 0;
const ok = (name, cond) => { console.log((cond ? "ok   " : "FAIL ") + name); if (!cond) fail++; };
const vig = "x".repeat(3000);
const essay = `CASE VIGNETTE:\n${vig}\n\nQUESTION:\nCalculate it.\n\nCANDIDATE'S RESPONSE:\n3.5%`;
let r = JSON.parse(build({ model: "claude-fable-5", stream: true, max_tokens: 99999, system: "SYS", messages: [{ role: "user", content: essay }] }).body);
ok("system becomes one cached block", Array.isArray(r.system) && r.system.length === 1 && r.system[0].text === "SYS" && r.system[0].cache_control.type === "ephemeral");
ok("vignette split into cached block + rest", Array.isArray(r.messages[0].content) && r.messages[0].content.length === 2 && r.messages[0].content[0].cache_control && !r.messages[0].content[1].cache_control);
ok("nothing lost in the split", r.messages[0].content[0].text === "CASE VIGNETTE:\n" + vig && r.messages[0].content[1].text.startsWith("QUESTION:\nCalculate it."));
ok("max_tokens clamped", r.max_tokens === 12000);
ok("no effort unless asked", r.output_config === undefined);
r = JSON.parse(build({ model: "claude-fable-5", stream: true, system: "SYS", messages: [{ role: "user", content: "QUESTION:\nA drill with no vignette" }] }).body);
ok("no vignette -> plain string", typeof r.messages[0].content === "string");
r = JSON.parse(build({ model: "claude-fable-5", stream: true, system: "SYS", messages: [{ role: "user", content: "CASE VIGNETTE:\nshort\n\nQUESTION:\nq" }] }).body);
ok("short vignette -> plain string", typeof r.messages[0].content === "string");
r = JSON.parse(build({ model: "claude-sonnet-5-5", stream: true, max_tokens: 6000, effort: "medium", system: "SYS", messages: [{ role: "user", content: "QUESTION:\nq" }] }).body);
ok("quick model allowed, effort forwarded", r.model === "claude-sonnet-5-5" && r.output_config.effort === "medium" && r.max_tokens === 6000);
r = JSON.parse(build({ model: "claude-sonnet-5-5", stream: true, effort: "max", system: "SYS", messages: [{ role: "user", content: "q" }] }).body);
ok("effort above the list dropped", r.output_config === undefined);
r = JSON.parse(build({ model: "claude-haiku-4-5-20251001", stream: true, effort: "low", system: "SYS", messages: [{ role: "user", content: "q" }] }).body);
ok("effort dropped for a model that rejects it", r.output_config === undefined);
r = JSON.parse(build({ model: "claude-fable-5", stream: true, system: "", messages: [{ role: "user", content: "q" }] }).body);
ok("empty system omitted", !("system" in r));
r = JSON.parse(build({ model: "claude-fable-5", stream: true, system: "S", tools: [{}], thinking: {}, messages: [{ role: "user", content: "q" }] }).body);
ok("unknown fields still dropped", !("tools" in r) && !("thinking" in r));
ok("unknown model still refused", !!build({ model: "claude-opus-9", stream: true, system: "S", messages: [{ role: "user", content: "q" }] }).error);
r = JSON.parse(build({ model: "claude-fable-5", stream: true, system: "S", messages: [{ role: "user", content: "a" }, { role: "assistant", content: essay }] }).body);
ok("only the first user message is split", typeof r.messages[1].content === "string");
const one = (model, extra = {}) => build({ model, stream: true, system: "S", messages: [{ role: "user", content: "q" }], ...extra });
for (const m of ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5"]) {
  const b = one(m, { effort: "high" });
  const withFb = JSON.parse(b.body), plain = JSON.parse(b.plainBody);
  ok(`${m}: fallbacks + beta, and a plain body to retry with`, withFb.fallbacks === "default" && b.beta === "server-side-fallback-2026-07-01" && !("fallbacks" in plain) && plain.output_config.effort === "high");
}
for (const m of ["claude-haiku-5-5", "claude-fable-5", "claude-opus-4-8", "claude-sonnet-4-6", "claude-haiku-4-5-20251001"]) {
  const b = one(m);
  ok(`${m}: allowed, no fallback beta`, !b.error && !b.beta && !b.plainBody && !("fallbacks" in JSON.parse(b.body)));
}
ok("haiku 5.5 takes effort and its own cap", JSON.parse(one("claude-haiku-5-5", { effort: "high", max_tokens: 9999 }).body).max_tokens === 4000 && JSON.parse(one("claude-haiku-5-5", { effort: "high" }).body).output_config.effort === "high");
ok("a caller cannot set fallbacks itself", !("fallbacks" in JSON.parse(one("claude-haiku-5-5", { fallbacks: [{ model: "x" }] }).body)));
process.exit(fail ? 1 : 0);
