// grader-proxy-worker.js
// Cloudflare Worker: holds the Anthropic API key so the iOS app never does.
//
// THREAT MODEL — read this before changing anything.
//
// PROXY_TOKEN is shipped inside the iOS app, so it reaches every install and
// is recoverable from any build. It is not a secret and must not be treated as
// one. An earlier version of it was also committed to this PUBLIC repository
// and sat readable for eight weeks; it has since been rotated.
//
// This worker does not try to keep the token secret. It makes holding the
// token useless for anything except grading an essay:
//
//   * a pinned model allowlist,
//   * a per-model max_tokens ceiling,
//   * a request body rebuilt from an allowlist, so this cannot be used as a
//     general-purpose Anthropic endpoint — no tools, no agents, no web search,
//     no code execution, no 200k-token prompts,
//   * a request size cap,
//   * an effort level limited to low / medium / high.
//
// Deliberately NOT here: spend metering and a kill-switch endpoint. Both need
// durable state, and both duplicate controls that already exist for free and
// hold even if this file is wrong:
//
//   * the SPEND CEILING belongs on the Anthropic workspace, where Anthropic
//     enforces it regardless of what this worker does;
//   * the KILL SWITCH is `wrangler secret put PROXY_TOKEN` with a fresh
//     value, which revokes every client instantly and needs no code.
//
// Secrets (wrangler secret put <NAME>):
//   ANTHROPIC_API_KEY  — the real Anthropic key
//   PROXY_TOKEN        — the value the app sends as a bearer token

// Keys must match GraderModel.rawValue and GraderModel.legacy.id, and
// maxTokens the matching caps, in CFAL3/Services/ClaudeGrader.swift. The app
// sends exactly these values, so clamping never affects real traffic — it
// only stops a caller asking for a 128k output.
//
// The first four are what the current app sends. The older four stay because
// builds already installed still send them, and because the app steps back
// to them when an account has no access to a current model.
//
// `effort` marks models that accept output_config.effort. Haiku 4.5 rejects
// the field outright, so it is forwarded only where this says so.
//
// `fallbacks` marks models whose safety classifiers can decline a request and
// that support a server-side rerun on another model. See REFUSAL FALLBACK.
const MODELS = {
  "claude-fable-5-2": { maxTokens: 12000, effort: true, fallbacks: true },
  "claude-opus-5-5": { maxTokens: 8000, effort: true, fallbacks: true },
  // Also ClaudeGrader.quickModel, for the one-tap "why did I miss this?".
  "claude-sonnet-5-5": { maxTokens: 6000, effort: true, fallbacks: true },
  // No server-side fallback exists for this model; adding the parameter
  // would do nothing on a decline.
  "claude-haiku-5-5": { maxTokens: 4000, effort: true },
  "claude-fable-5": { maxTokens: 12000, effort: true },
  "claude-opus-4-8": { maxTokens: 8000, effort: true },
  "claude-sonnet-4-6": { maxTokens: 4000, effort: true },
  "claude-haiku-4-5": { maxTokens: 2000 },
  // The date-suffixed spelling the app actually sends for Haiku.
  "claude-haiku-4-5-20251001": { maxTokens: 2000 },
};

// REFUSAL FALLBACK
//
// The newest models run classifiers that can decline a request outright: a
// normal 200 whose stop reason is "refusal" and whose content is empty. For a
// finance essay that is unlikely, but when it happens the candidate has
// written an answer and gets nothing back. With this, the API reruns a
// declined request on the model Anthropic recommends for that category,
// inside the same call.
//
// It is a beta. If the header or the parameter is ever rejected, the request
// is sent again without them (see the fetch handler), so the worst case is
// the behaviour there was before: a decline is a decline.
const FALLBACK_BETA = "server-side-fallback-2026-07-01";

// The levels the app is allowed to ask for. "xhigh" and "max" exist upstream
// and are left out on purpose: nothing here needs them, and they are the
// expensive end of the range.
const EFFORT_LEVELS = new Set(["low", "medium", "high"]);

// PROMPT CACHING
//
// Every grade resends the same instruction block, and every question in a
// case resends the same vignette. Both are marked as cache breakpoints so a
// repeat within five minutes is read at about a tenth of the input price.
//
// The app knows nothing about this. It sends `system` as a string and the
// user message as a string, exactly as before, and the split happens here:
// the app's messages start "CASE VIGNETTE:\n...\n\nQUESTION:\n...", and
// everything before that marker is the part that repeats.
//
// Two things this does not do. It does not cache below the model's minimum
// prefix (about 500 tokens on the newest models, 1,000 on Opus 4.8 and Sonnet
// 4.6, 4,000 on Haiku 4.5) -- the API ignores the marker silently there, so
// Haiku grades are simply not discounted. And it does not cache across
// models: a diagnosis on the quick model and a grade on the picker's model
// keep separate entries.
const CACHE = { type: "ephemeral" };
const VIGNETTE_PREFIX = "CASE VIGNETTE:\n";
const QUESTION_MARKER = "\n\nQUESTION:\n";
// Not worth a breakpoint for a few lines: a vignette this short is below the
// minimum on its own and only rides along with the instruction block.
const MIN_CACHED_VIGNETTE_CHARS = 1200;

/**
 * The first user message as content blocks, with the vignette as its own
 * cached block when there is one. Anything that does not have the expected
 * shape goes through as the plain string it arrived as.
 */
function withCachedVignette(content) {
  if (!content.startsWith(VIGNETTE_PREFIX)) return content;
  const cut = content.indexOf(QUESTION_MARKER);
  if (cut < MIN_CACHED_VIGNETTE_CHARS) return content;
  return [
    { type: "text", text: content.slice(0, cut), cache_control: CACHE },
    // Leading newlines dropped: a text block may not be whitespace-only, and
    // the question reads the same without them.
    { type: "text", text: content.slice(cut).replace(/^\n+/, "") },
  ];
}

// Measured against the bundled content: the largest real grading request is
// ~12,200 characters of content and ~18 KB of body, so these sit at roughly
// three times the worst legitimate case.
const MAX_BODY_BYTES = 65536;
const MAX_SYSTEM_CHARS = 24000;
const MAX_CONTENT_CHARS = 40000;
const MAX_MESSAGES = 2;

/** Anthropic-shaped error, so the app's existing parseAPIErrorMessage works. */
function apiError(status, type, message) {
  return new Response(
    JSON.stringify({ type: "error", error: { type, message } }),
    { status, headers: { "content-type": "application/json" } }
  );
}

/** Length-independent compare, so a wrong token leaks nothing by timing. */
function tokenEquals(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/**
 * Rebuild the upstream body from an allowlist. Nothing the caller sent is
 * forwarded verbatim — this is the control that stops the proxy being a
 * general Anthropic endpoint. Unknown top-level fields (tools, thinking,
 * mcp_servers, container, betas, ...) are dropped on the floor.
 */
function buildUpstreamBody(raw) {
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) {
    return { error: "body must be a JSON object" };
  }

  const spec = MODELS[raw.model];
  if (!spec) return { error: `model not allowed: ${String(raw.model).slice(0, 64)}` };

  // The app always streams; refusing non-streaming keeps the surface to one shape.
  if (raw.stream !== true) return { error: "stream must be true" };

  const system = raw.system;
  if (typeof system !== "string" || system.length > MAX_SYSTEM_CHARS) {
    return { error: `system must be a string under ${MAX_SYSTEM_CHARS} characters` };
  }

  if (!Array.isArray(raw.messages) || raw.messages.length === 0 || raw.messages.length > MAX_MESSAGES) {
    return { error: `messages must be an array of 1-${MAX_MESSAGES} items` };
  }

  const messages = [];
  let contentChars = 0;
  for (const m of raw.messages) {
    if (typeof m !== "object" || m === null) return { error: "malformed message" };
    if (m.role !== "user" && m.role !== "assistant") return { error: "bad message role" };
    if (typeof m.content !== "string") return { error: "message content must be a string" };
    contentChars += m.content.length;
    if (contentChars > MAX_CONTENT_CHARS) return { error: "messages too long" };
    const first = messages.length === 0 && m.role === "user";
    messages.push({
      role: m.role,
      content: first ? withCachedVignette(m.content) : m.content,
    });
  }

  const requested = Number.isInteger(raw.max_tokens) ? raw.max_tokens : spec.maxTokens;
  const maxTokens = Math.max(1, Math.min(requested, spec.maxTokens));

  const upstream = {
    model: raw.model,
    max_tokens: maxTokens,
    stream: true,
    // An empty text block is rejected upstream, so an empty system prompt is
    // left out rather than wrapped.
    ...(system.length > 0
      ? { system: [{ type: "text", text: system, cache_control: CACHE }] }
      : {}),
    messages,
  };

  // A value outside the list, or a model that does not take the field, is
  // dropped rather than refused: effort is a tuning hint, and losing it must
  // not cost the candidate their grade.
  if (spec.effort && EFFORT_LEVELS.has(raw.effort)) {
    upstream.output_config = { effort: raw.effort };
  }

  if (!spec.fallbacks) return { body: JSON.stringify(upstream) };
  return {
    body: JSON.stringify({ ...upstream, fallbacks: "default" }),
    beta: FALLBACK_BETA,
    plainBody: JSON.stringify(upstream),
  };
}

export default {
  async fetch(request, env) {
    if (request.method !== "POST") {
      return new Response("method not allowed", { status: 405 });
    }

    const auth = request.headers.get("Authorization") || "";
    if (!auth.startsWith("Bearer ") || !tokenEquals(auth.slice(7), env.PROXY_TOKEN || "")) {
      console.log(JSON.stringify({
        event: "unauthorized",
        ip: request.headers.get("cf-connecting-ip"),
        country: request.cf?.country,
      }));
      return new Response("unauthorized", { status: 401 });
    }

    if (Number(request.headers.get("content-length") || 0) > MAX_BODY_BYTES) {
      return apiError(400, "invalid_request_error", "request too large");
    }

    let text;
    try {
      text = await request.text();
    } catch {
      return apiError(400, "invalid_request_error", "unreadable body");
    }
    if (new TextEncoder().encode(text).length > MAX_BODY_BYTES) {
      return apiError(400, "invalid_request_error", "request too large");
    }

    let parsed;
    try {
      parsed = JSON.parse(text);
    } catch {
      return apiError(400, "invalid_request_error", "body is not JSON");
    }

    const built = buildUpstreamBody(parsed);
    if (built.error) {
      return apiError(400, "invalid_request_error", built.error);
    }

    const send = (body, beta) =>
      fetch("https://api.anthropic.com/v1/messages", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": env.ANTHROPIC_API_KEY,
          "anthropic-version": "2023-06-01",
          ...(beta ? { "anthropic-beta": beta } : {}),
        },
        body,
      });

    let upstream;
    try {
      upstream = await send(built.body, built.beta);
      // A 400 on a request that carried the fallback beta may be the beta
      // itself being refused. Once more without it: a grade with no refusal
      // fallback is worth more than no grade. A 400 for any other reason
      // fails the same way again and is returned as it is.
      if (upstream.status === 400 && built.plainBody) {
        console.log(JSON.stringify({ event: "fallback_beta_retry" }));
        upstream = await send(built.plainBody, null);
      }
    } catch (e) {
      console.log(JSON.stringify({ event: "upstream_error", error: String(e) }));
      return apiError(502, "api_error", "Upstream request failed.");
    }

    // Stream straight through. The app reads SSE via URLSession.bytes, so
    // buffering here would break every grade.
    return new Response(upstream.body, {
      status: upstream.status,
      headers: { "content-type": "application/json" },
    });
  },
};
