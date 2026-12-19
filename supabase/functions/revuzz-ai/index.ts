/* ============================================================
   revuzz-ai - Supabase Edge Function
   ============================================================
   Turns a student's handout into a summary, quiz questions or an
   answer about the notes.

   The model key lives ONLY here, in Supabase secrets. The browser
   never sees it and cannot call the provider directly:

     browser  --JWT-->  revuzz-ai  --AI_API_KEY-->  provider

   Actions
     status     { }                        -> is AI configured, how much quota is left
     summary    { lesson_id | text }       -> short summary + key terms
     questions  { lesson_id | text, count, types } -> ready-to-play questions
     ask        { lesson_id | text, question }      -> answer + quoted sentences

   Secrets (Project Settings -> Edge Functions -> Secrets):
     AI_PROVIDER     none | mock | openai          (default none)
     AI_BASE_URL     https://api.groq.com/openai/v1
     AI_MODEL        openai/gpt-oss-20b
     AI_API_KEY      <key>
     AI_TIMEOUT_MS   60000      optional
     AI_MAX_CHARS    30000      optional, lesson text sent to the model
     AI_GLOBAL_DAILY 400        optional, calls per day across the whole class
     AI_ALLOWED_ORIGIN *        optional, lock CORS to your site

   "mock" is a clearly-labelled stand-in: it builds questions from the
   text with simple rules so the whole pipeline can be tested without
   a key. It is never presented as a real model.
   ============================================================ */

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4'

const SUPABASE_URL = Deno.env.get('SUPABASE_URL') ?? ''
const ANON_KEY = Deno.env.get('SUPABASE_ANON_KEY') ?? ''
const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''

const PROVIDER = (Deno.env.get('AI_PROVIDER') ?? 'none').trim().toLowerCase()
const GEMINI = PROVIDER === 'gemini'
const DEFAULT_BASE = GEMINI ? 'https://generativelanguage.googleapis.com/v1beta/openai' : ''
const BASE_URL = (Deno.env.get('AI_BASE_URL') ?? DEFAULT_BASE).trim().replace(/\/+$/, '')
const MODEL = (Deno.env.get('AI_MODEL') ?? (GEMINI ? 'gemini-3.8-flash' : '')).trim()
const MODEL_FALLBACK = (Deno.env.get('AI_MODEL_FALLBACK') ?? (GEMINI ? 'gemini-3.5-flash-lite' : '')).trim()
const AI_KEYS = keyList(Deno.env.get('AI_API_KEYS') ?? Deno.env.get('AI_API_KEY') ?? '')
const AI_KEY = AI_KEYS[0] ?? ''
const TIMEOUT_MS = intEnv('AI_TIMEOUT_MS', 60000, 5000, 120000)
const MAX_CHARS = intEnv('AI_MAX_CHARS', 30000, 2000, 60000)
const GLOBAL_DAILY = intEnv('AI_GLOBAL_DAILY', 400, 0, 100000)
const MAX_QUESTIONS = intEnv('AI_MAX_QUESTIONS', 50, 1, 50)
const ALLOWED_ORIGIN = (Deno.env.get('AI_ALLOWED_ORIGIN') ?? '*').trim()

/* Mirrors the constants in revuzz_ai_reserve() so "x of 30 left" is
   truthful. If you change one, change the other. */
const CAP_CALLS = 30
const CAP_QUESTIONS = 300

const MOCK = PROVIDER === 'mock'
const OPENAI = (PROVIDER === 'openai' || GEMINI) && !!BASE_URL && !!MODEL && AI_KEYS.length > 0
const CONFIGURED = MOCK || OPENAI

const TYPES = ['mc', 'tf', 'id', 'en'] as const
type QType = typeof TYPES[number]

/* QUESTION STYLE
   'test' (default) formal exam / summative / long-quiz multiple choice:
          a one- or two-sentence stem, four short parallel options.
   'classic' the original Revuzz style: 40-90 character prompts, 1-3 word options.
   Set the function secret QUESTION_STYLE=classic to revert, or change 'test'
   to 'classic' on the next line, then redeploy revuzz-ai. */
const QUESTION_STYLE = (Deno.env.get('QUESTION_STYLE') ?? 'test').trim().toLowerCase() === 'classic' ? 'classic' : 'test'
const TEST_STYLE = QUESTION_STYLE === 'test'
const PROMPT_MAX = TEST_STYLE ? 300 : 120
const CHOICE_MAX = TEST_STYLE ? 100 : 30

function intEnv(name: string, fallback: number, min: number, max: number): number {
  const raw = Number(Deno.env.get(name) ?? '')
  if (!Number.isFinite(raw) || raw <= 0) return fallback
  return Math.min(Math.max(Math.round(raw), min), max)
}

/* AI_API_KEYS accepts commas, semicolons or newlines so a teacher can paste a
   pool of keys. AI_API_KEY still works for a single key. */
function keyList(raw: string): string[] {
  return [...new Set(String(raw ?? '')
    .split(/[\s,;]+/)
    .map((k) => k.trim())
    .filter(Boolean))]
}

function cors(extra: Record<string, string> = {}): Record<string, string> {
  return {
    'access-control-allow-origin': ALLOWED_ORIGIN,
    'access-control-allow-headers': 'authorization, x-client-info, apikey, content-type',
    'access-control-allow-methods': 'POST, OPTIONS',
    'access-control-max-age': '86400',
    ...extra,
  }
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: cors({ 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' }),
  })
}

function fail(error: string, status: number, message?: string, extra: Record<string, unknown> = {}) {
  return json({ ok: false, error, message: message ?? error, ...extra }, status)
}

const admin = createClient(SUPABASE_URL, SERVICE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
})

/* ---------------- request handling ---------------- */

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors() })
  if (req.method !== 'POST') return fail('method_not_allowed', 405)

  const declared = Number(req.headers.get('content-length') ?? 0)
  if (declared > 400_000) return fail('payload_too_large', 413, 'That file is too big for one request.')

  let body: Record<string, unknown> = {}
  try {
    body = (await req.json()) as Record<string, unknown>
  } catch {
    return fail('bad_request', 400, 'Send a JSON body.')
  }
  const action = String(body.action ?? '').trim()

  const auth = req.headers.get('authorization') ?? ''
  const token = auth.replace(/^Bearer\s+/i, '').trim()
  if (!token) return fail('not_signed_in', 401, 'Log in first.')

  const userClient = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  })

  let uid = ''
  try {
    const { data, error } = await userClient.auth.getUser(token)
    if (error || !data?.user) return fail('not_signed_in', 401, 'Your session expired. Log in again.')
    uid = data.user.id
  } catch {
    return fail('not_signed_in', 401, 'Your session expired. Log in again.')
  }

  try {
    switch (action) {
      case 'status': return await status(userClient)
      case 'summary':
      case 'questions':
      case 'reword':
      case 'ask': break
      default: return fail('bad_request', 400, 'Unknown action.')
    }

    if (!CONFIGURED) {
      return fail('ai_not_configured', 503,
        'AI is not configured yet. Ask the admin to add an AI key in Supabase.')
    }

    const lesson = await loadLesson(userClient, body)
    if ('error' in lesson) return fail(lesson.error, lesson.status, lesson.message)

    if (GLOBAL_DAILY > 0) {
      const used = await globalCallsToday(userClient)
      if (used >= GLOBAL_DAILY) {
        return fail('global_limit', 429,
          'The class AI budget for today is used up. Try again tomorrow.')
      }
    }

    const count = action === 'questions' || action === 'reword'
      ? Math.min(Math.max(Number(body.count) || 8, 1), MAX_QUESTIONS)
      : 0
    const types = action === 'questions' || action === 'reword' ? pickTypes(body.types) : []

    /* Charge before the call: a request the provider rejects still cost a
       round trip, and charging first means two tabs cannot spend 2x. A
       failed provider call is refunded below. */
    const quota = await reserve(userClient, 1, count)
    if (!quota.ok) {
      return fail('daily_limit', 429,
        'That is all the AI help for today. It resets at midnight Manila time.',
        { quota: quotaView(quota) })
    }

    let payload: Record<string, unknown>
    try {
      if (action === 'summary') payload = await doSummary(lesson)
      else if (action === 'questions') payload = await doQuestions(lesson, count, types)
      else if (action === 'reword') payload = await doReword(lesson, count, types, body.questions)
      else payload = await doAsk(lesson, String(body.question ?? ''))
    } catch (e) {
      await refund(uid, 1, count)
      const msg = String((e as Error)?.message ?? e)
      console.error('[revuzz-ai] provider failed:', msg)
      if (/timeout|aborted/i.test(msg)) {
        return fail('provider_timeout', 504, 'The AI took too long to answer. Try again.')
      }
      return fail('provider_error', 502, 'The AI service did not answer. Try again in a minute.')
    }

    return json({
      ok: true,
      mode: MOCK ? 'demo' : 'live',
      ...payload,
      quota: quotaView(quota),
    })
  } catch (e) {
    console.error('[revuzz-ai] unhandled:', e)
    return fail('server_error', 500, 'Something went wrong on the server.')
  }
})

/* ---------------- auth / quota ---------------- */

type QuotaRow = {
  ok: boolean
  reason?: string
  used?: number
  used_questions?: number
  left?: number
  cap?: number
  cap_questions?: number
}

function quotaView(q: QuotaRow) {
  const used = Number(q.used ?? 0)
  const cap = Number(q.cap ?? CAP_CALLS)
  return {
    used,
    cap,
    left: Math.max(0, cap - used),
    questions_used: Number(q.used_questions ?? 0),
    questions_cap: Number(q.cap_questions ?? CAP_QUESTIONS),
  }
}

async function reserve(
  userClient: ReturnType<typeof createClient>,
  calls: number,
  questions: number,
): Promise<QuotaRow> {
  /* Runs as the signed-in student (auth.uid()), so the counter is theirs.
     The caps are constants inside the SQL function - see the comment there
     about why they cannot be parameters. */
  const { data, error } = await userClient.rpc('revuzz_ai_reserve', {
    p_calls: calls,
    p_questions: questions,
  })
  if (error) throw error
  return (data ?? { ok: false, reason: 'quota_unavailable' }) as QuotaRow
}

async function refund(uid: string, calls: number, questions: number) {
  try {
    await admin.rpc('revuzz_ai_refund', { p_user: uid, p_calls: calls, p_questions: questions })
  } catch { /* quota is best-effort; never fail the request for it */ }
}

async function globalCallsToday(userClient: ReturnType<typeof createClient>): Promise<number> {
  const { data, error } = await userClient.rpc('revuzz_ai_class_used')
  if (error) {
    console.error('[revuzz-ai] class usage read failed:', error.message)
    return 0
  }
  return Number(data ?? 0)
}

/* Quota is read through a security-definer RPC with the student's JWT, so the
   function needs no service-role key for a plain status check. */
async function quotaNow(userClient: ReturnType<typeof createClient>) {
  const { data } = await userClient.rpc('revuzz_ai_quota')
  const row = (data ?? {}) as { used?: number; questions?: number }
  const used = Number(row.used ?? 0)
  return {
    used,
    cap: CAP_CALLS,
    left: Math.max(0, CAP_CALLS - used),
    questions_used: Number(row.questions ?? 0),
    questions_cap: CAP_QUESTIONS,
  }
}

async function status(userClient: ReturnType<typeof createClient>) {
  const quota = await quotaNow(userClient)
  let globalUsed = 0
  if (GLOBAL_DAILY > 0) globalUsed = await globalCallsToday(userClient)
  return json({
    ok: true,
    configured: CONFIGURED,
    mode: MOCK ? 'demo' : OPENAI ? 'live' : 'off',
    provider: MOCK ? 'mock' : OPENAI ? (GEMINI ? 'gemini' : 'openai') : 'none',
    model: OPENAI ? MODEL : null,
    model_fallback: OPENAI && MODEL_FALLBACK && MODEL_FALLBACK !== MODEL ? MODEL_FALLBACK : null,
    key_count: MOCK ? 0 : AI_KEYS.length,
    limits: {
      questions_per_request: MAX_QUESTIONS,
      lesson_chars: MAX_CHARS,
    },
    quota,
    class_quota: GLOBAL_DAILY > 0
      ? { used: globalUsed, cap: GLOBAL_DAILY, left: Math.max(0, GLOBAL_DAILY - globalUsed) }
      : null,
  })
}

/* ---------------- lesson text ---------------- */

type Lesson = { title: string; text: string; truncated: boolean }

async function loadLesson(
  userClient: ReturnType<typeof createClient>,
  body: Record<string, unknown>,
): Promise<Lesson | { error: string; status: number; message: string }> {
  const id = String(body.lesson_id ?? '').trim()
  if (id) {
    if (!/^[0-9a-f-]{36}$/i.test(id)) {
      return { error: 'bad_request', status: 400, message: 'Unknown lesson.' }
    }
    /* Read with the student's own token: row level security is the check
       that this lesson belongs to them. */
    const { data, error } = await userClient
      .from('lessons')
      .select('title,body')
      .eq('id', id)
      .maybeSingle()
    if (error) throw error
    if (!data) return { error: 'lesson_not_found', status: 404, message: 'That handout is not yours, or was deleted.' }
    return clip(String(data.title ?? 'Lesson'), String(data.body ?? ''))
  }

  const text = String(body.text ?? '').trim()
  if (text.length < 40) {
    return { error: 'missing_text', status: 400, message: 'Upload a handout or paste at least a paragraph.' }
  }
  if (text.length > 20000) {
    return { error: 'text_too_long', status: 413, message: 'Paste up to 20,000 characters, or upload the file.' }
  }
  return clip(String(body.title ?? 'Pasted notes'), text)
}

function clip(title: string, text: string): Lesson {
  const clean = text.replace(/\r\n/g, '\n').replace(/[ \t]+\n/g, '\n').trim()
  return {
    title: title.slice(0, 120),
    text: clean.slice(0, MAX_CHARS),
    truncated: clean.length > MAX_CHARS,
  }
}

/* Tagalog and Taglish use many short function words. Counting those markers
   is enough to tell the model which language the handout was written in, so a
   Filipino handout does not come back with English questions. */
const FILIPINO_MARKERS = new Set(('ang ng mga ay sa hindi ito iyan iyon siya sila kung dahil para isang ' +
  'mayroon wala ako ikaw kami tayo kayo po naman lang din rin ba mo ko niya nito doon dito saan ' +
  'paano bakit ano sino kailan pag mula hanggang bilang ginagamit tulad araw tao bansa wika mundo ' +
  'ating kanilang kanyang opo oo meron dapat pwede maaari gawin ginagawa nagiging upang kapag ' +
  'habang pagkatapos bago ngayon kahapon bukas mabuti masama malaki maliit mahalaga iba lahat ' +
  'marami kaunti isa dalawa tatlo apat lima').split(' '))

const ENGLISH_MARKERS = new Set(('the and of to in is are was were that this with for from by as on ' +
  'it be have has not but or which what when where why how their there they we you your our can ' +
  'will would should could about into than then also such these those each between because ' +
  'through during more most some only other use used using who whom whose been being does did ' +
  'doing too very just over under again once here all any both few no nor own same so').split(' '))

function lessonLanguage(lesson: Lesson): 'English' | 'Tagalog' | 'Taglish' {
  const words = `${lesson.title} ${lesson.text}`.toLowerCase().match(/[a-zñ'-]+/g) ?? []
  let fil = 0
  let eng = 0
  for (const word of words) {
    if (FILIPINO_MARKERS.has(word)) fil++
    if (ENGLISH_MARKERS.has(word)) eng++
  }
  if (fil < 1 || fil < eng * 0.08) return 'English'
  return fil >= eng * 1.25 ? 'Tagalog' : 'Taglish'
}

function languageRule(lesson: Lesson): string {
  const lang = lessonLanguage(lesson)
  if (lang === 'Tagalog') {
    return 'LESSON LANGUAGE: Tagalog/Filipino. Write every question, choice, true/false statement, answer, and topic in Tagalog. Do not translate the handout into English.'
  }
  if (lang === 'Taglish') {
    return 'LESSON LANGUAGE: Taglish. Match the handout\'s natural mix of Tagalog and English. Keep the questions in that same mix; do not rewrite everything in pure English.'
  }
  return 'LESSON LANGUAGE: English. Write every question, choice, true/false statement, answer, and topic in English. Do not translate the handout into Filipino.'
}

/* ---------------- provider ---------------- */

const SYSTEM_CLASSIC = [
  'You are a careful quiz writer for Revuzz, a Philippine high-school review game.',
  'You work only from the lesson text the user provides.',
  'Never add facts that are not in the text, and never guess an answer.',
  'Write the question itself, not a task instruction. Never start with "Based from this sentence", "In this sentence", "Make the sentence full", "Complete the sentence", "Fill in the blank", "Using this sentence", "From this sentence", "According to this sentence", or any similar phrase. Never refer to the sentence, statement, passage, text, handout, lesson, notes, reading, module, or source in the question.',
  'Never write a generic prompt such as "Which is the correct answer?", "What answer is the best?", "Pick an answer suited in this question", "Choose the best answer", "Select the correct option", "Which answer is correct?", or any wording that asks the student to pick an option instead of asking about the content. Every prompt must name the fact, term, event, person, process, or relationship being tested.',
  'If the text is too short or does not contain the requested material, say so in the JSON instead of inventing it.',
  'Write in the same language as the lesson (English, Filipino or Taglish), following the LESSON LANGUAGE instruction exactly.',
  'When the same fact appears more than once, rewrite the whole question and answer wording so it is genuinely different, not the same prompt with a prefix. Keep the same correct answer.',
  'Keep every question short and precise: a prompt of 40-90 characters (never more than 120).',
  'Multiple-choice options are 1-3 words (24 characters at most), all about the same length, and the correct option is never the longest.',
  'Use the plain words of the lesson; never pad a question to sound impressive.',
  'Reply with JSON only - no markdown, no commentary.',
].join(' ')

const SYSTEM_TEST = [
  'You are a careful exam writer for Revuzz, a Philippine school review game.',
  'You write formal exam items in the style of a college pre-test, post-test, summative quiz, or long quiz. The user lists the allowed question types (multiple choice, true or false, identification, enumeration); write ONLY those types, never any other, and share the questions out as evenly as you can among the allowed types.',
  'You work only from the lesson text the user provides.',
  'Never add facts that are not in the text, and never guess an answer.',
  'Write the question itself, not a task instruction. Never start with "Based from this sentence", "In this sentence", "Make the sentence full", "Complete the sentence", "Fill in the blank", "Using this sentence", "From this sentence", "According to this sentence", or any similar phrase. Never refer to the sentence, statement, passage, text, handout, lesson, notes, reading, module, or source in the question.',
  'Never write a generic prompt such as "Which is the correct answer?", "What answer is the best?", "Pick an answer suited in this question", "Choose the best answer", "Select the correct option", "Which answer is correct?", or any wording that asks the student to pick an option instead of asking about the content. Every prompt must name the fact, term, event, person, process, or relationship being tested.',
  'If the text is too short or does not contain the requested material, say so in the JSON instead of inventing it.',
  'Write in the same language as the lesson (English, Filipino or Taglish), following the LESSON LANGUAGE instruction exactly.',
  'When the same fact appears more than once, rewrite the whole question and answer wording so it is genuinely different, not the same prompt with a prefix. Keep the same correct answer.',
  'Use a balanced mix: about half direct recall items and half short application scenarios. Not every item needs a scenario.',
  'Each item has a one- or two-sentence stem that asks one clear thing. Multiple-choice items have exactly four options; the other types have none.',
  'Keep every item compact. Options are short phrases of 1-12 words (100 characters at most), in the same grammatical form and about the same length.',
  'Do not pad or lengthen an option to make it sound more complete. The correct option must never be the longest one.',
  'Wrong options are real terms or ideas from the same lesson that a careless student could confuse with the right one.',
  'Never mention the handout, lesson, notes, text, reading, module, or source in a question or option. Never write "According to the handout", "Based from the handout", "Based on the handout", "From the lesson", "In the text", or anything similar; ask the content directly.',
  'Never use "all of the above", "none of the above", "both A and B" or joke options.',
  'Reply with JSON only - no markdown, no commentary.',
].join(' ')

const SYSTEM = TEST_STYLE ? SYSTEM_TEST : SYSTEM_CLASSIC

const MODELS = [...new Set([MODEL, MODEL_FALLBACK].filter(Boolean))]
let keyCursor = 0

async function chat(messages: Array<{ role: string; content: string }>, maxTokens: number): Promise<string> {
  let lastErr: Error | null = null
  const attempts = Math.max(2, Math.min(4, AI_KEYS.length * 2))
  for (let attempt = 0; attempt < attempts; attempt++) {
    const key = AI_KEYS[(keyCursor + attempt) % AI_KEYS.length]
    const model = MODELS[Math.min(MODELS.length - 1, Math.floor(attempt / Math.max(1, AI_KEYS.length)))] || MODEL
    const ctrl = new AbortController()
    const timer = setTimeout(() => ctrl.abort(), TIMEOUT_MS)
    try {
      const body: Record<string, unknown> = {
        model,
        messages,
        temperature: 0.4,
        max_tokens: maxTokens,
        response_format: { type: 'json_object' },
      }
      /* Gemini 3 cannot switch thinking off, but low effort is enough for
         structured quiz writing and keeps latency down. */
      if (GEMINI) body.reasoning_effort = 'low'
      const res = await fetch(`${BASE_URL}/chat/completions`, {
        method: 'POST',
        headers: { 'content-type': 'application/json', authorization: `Bearer ${key}` },
        body: JSON.stringify(body),
        signal: ctrl.signal,
      })
      const raw = await res.text()
      if (!res.ok) {
        /* A used-up key, a bad key and a provider outage are all reasons to
           try the next key. A malformed request is not. */
        const retryable = [401, 403, 404, 429].includes(res.status) || res.status >= 500
        lastErr = new Error(`provider ${res.status}: ${raw.slice(0, 300)}`)
        if (!retryable) throw lastErr
      } else {
        const parsed = JSON.parse(raw) as {
          choices?: Array<{ message?: { content?: string } }>
          error?: { message?: string }
        }
        if (parsed.error?.message) throw new Error(parsed.error.message)
        const content = parsed.choices?.[0]?.message?.content
        if (!content) throw new Error('provider returned an empty message')
        keyCursor = (keyCursor + 1) % Math.max(1, AI_KEYS.length)
        return content
      }
    } catch (e) {
      lastErr = e as Error
      if (/aborted|timeout/i.test(lastErr.message)) throw lastErr
    } finally {
      clearTimeout(timer)
    }
    await new Promise((r) => setTimeout(r, 600))
  }
  throw lastErr ?? new Error('provider failed')
}

function parseJsonLoose(raw: string): Record<string, unknown> | null {
  let t = String(raw ?? '').trim()
  if (t.startsWith('```')) t = t.replace(/^```[a-zA-Z]*\s*/, '').replace(/```\s*$/, '')
  const a = t.indexOf('{')
  const b = t.lastIndexOf('}')
  if (a >= 0 && b > a) t = t.slice(a, b + 1)
  const tries = [t, t.replace(/,\s*([}\]])/g, '$1')]
  for (const candidate of tries) {
    try {
      const v = JSON.parse(candidate)
      if (v && typeof v === 'object') return v as Record<string, unknown>
    } catch { /* next */ }
  }
  return null
}

/* ---------------- actions ---------------- */

async function doSummary(lesson: Lesson): Promise<Record<string, unknown>> {
  if (MOCK) return mockSummary(lesson)
  const raw = await chat([
    { role: 'system', content: SYSTEM },
    {
      role: 'user',
      content: `Summarise this lesson for a student revising for a quiz.\n\n` +
        `Return JSON: {"summary":"2-4 short sentences","key_points":["short, precise takeaway"],"key_terms":[{"term":"...","definition":"one short sentence"}]}\n` +
        `The summary must actually explain the main idea, not just repeat the title. ` +
        `Give 4-6 key points, each one sentence or less and grounded only in the lesson text. ` +
        `Give 4-8 key terms, each defined using only the lesson text.\n\n` +
        `LESSON TITLE: ${lesson.title}\n\nLESSON TEXT:\n${lesson.text}`,
    },
  ], 900)

  const data = parseJsonLoose(raw)
  const summary = clean(String(data?.summary ?? ''), 1200)
  if (!summary) throw new Error('model returned no summary')
  const keyPoints = Array.isArray(data?.key_points)
    ? (data!.key_points as unknown[]).map((p) => clean(String(p ?? ''), 160)).filter(Boolean).slice(0, 6)
    : []
  const keyTerms = Array.isArray(data?.key_terms)
    ? (data!.key_terms as unknown[])
        .map((t) => {
          const o = (t ?? {}) as Record<string, unknown>
          return { term: clean(String(o.term ?? ''), 60), definition: clean(String(o.definition ?? ''), 200) }
        })
        .filter((t) => t.term && t.definition)
        .slice(0, 8)
    : []
  return { summary, key_points: keyPoints, key_terms: keyTerms, truncated: lesson.truncated }
}

function classicPrompt(lesson: Lesson, count: number, types: QType[]): string {
  return `Write ${count} quiz questions from this lesson.\n\n` +
    `${languageRule(lesson)}\n` +
    `Allowed types: ${types.join(', ')}.\n` +
    `Return JSON exactly like this:\n` +
    `{"questions":[` +
    `{"type":"mc","prompt":"...","choices":["correct answer","wrong","wrong","wrong"],"answer":"correct answer","topic":"..."},` +
    `{"type":"tf","prompt":"...","answer":true,"topic":"..."},` +
    `{"type":"id","prompt":"...","answer":["accepted answer"],"topic":"..."},` +
    `{"type":"en","prompt":"Name the two ...","answer":["item one","item two"],"topic":"..."}]}\n\n` +
    `Rules:\n` +
    `- Keep prompts short and precise: 40-90 characters, never more than 120. Ask one fact per question, in the wording of the lesson.\n` +
    `- mc: exactly 4 choices, only one correct, "answer" must be one of the choices. Each choice is 1-3 words (24 characters at most) and the choices must be about the same length. The correct choice must never be the longest one. Wrong choices must be plausible but clearly wrong.\n` +
    `- tf: a single short statement, answer true or false. No compound sentences.\n` +
    `- tf balance: about half of the tf statements must be false. A false statement changes exactly one fact (swap two terms, a number, or a place) so it looks right at a glance. Never send a set of tf questions where almost every answer is true.\n` +
    `- id: one short answer (1-4 words), up to 3 accepted spellings in "answer".\n` +
    `- en: the question must ask for 2-4 specific items; "answer" lists exactly those items, 1-3 words each.\n` +
    `- Cover the entire lesson from beginning to end. Use every paragraph and section. Ask about each distinct fact, definition, example, number, person, process, or relationship before asking about the same fact again.\n` +
    `- If the lesson has fewer distinct facts than the requested count, reword an existing question with a different sentence structure and keep the same answer. Never send the same question twice.\n` +
    `- Do not use "all of the above" or joke options.\n` +
    `- Never use generic instruction stems such as "Which choice is correct?", "Select the best answer", "Choose the correct option", "Identify the term", "What is the term?", "State whether...", "Mark this...", "Complete the sentence", or "Fill in the blank". Ask the content directly.\n` +
    `- Never write "Which is the correct answer?", "What answer is the best?", "Pick an answer suited in this question", "Which answer is correct?", or any other prompt that only asks the student to choose an option. Name the fact being tested.\n` +
    `- Do not start with "Based from this sentence", "In this sentence", "Make the sentence full", or any reference to the sentence, statement, passage, or text.\n\n` +
    `LESSON TITLE: ${lesson.title}\n\nLESSON TEXT:\n${lesson.text}`
}

function testPrompt(lesson: Lesson, count: number, types: QType[]): string {
  return `Write exactly ${count} questions for a college pre-test, post-test, summative quiz, or long quiz.\n\n` +
    `${languageRule(lesson)}\n` +
    `Allowed types: ${types.join(', ')}. Use ONLY these types and share the ${count} questions out as evenly as you can among them. Never write a type that is not listed (for example, no multiple-choice items unless \"mc\" is listed).\n` +
    `Return JSON exactly like this:\n` +
    `{\"questions\":[` +
    `{\"type\":\"mc\",\"prompt\":\"A seller clearly lists the price, shipping fee and return policy. Which ethical principle is shown?\",\"choices\":[\"Transparency\",\"Autonomy\",\"Persistence\",\"Accountability\"],\"answer\":\"Transparency\",\"topic\":\"...\"},` +
    `{\"type\":\"tf\",\"prompt\":\"...\",\"answer\":true,\"topic\":\"...\"},` +
    `{\"type\":\"id\",\"prompt\":\"...\",\"answer\":[\"accepted answer\"],\"topic\":\"...\"},` +
    `{\"type\":\"en\",\"prompt\":\"Name the two ...\",\"answer\":[\"item one\",\"item two\"],\"topic\":\"...\"}]}\n\n` +
    `Rules:\n` +
    `- Use a balanced mix: about half direct recall items and half short application scenarios. Not every item needs a scenario.\n` +
    `- The stem is 1-2 sentences, 50-260 characters, never more than 300. Ask exactly one thing. Do not name the answer inside the stem.\n` +
    `- mc: exactly 4 choices, only one correct, \"answer\" must be one of the choices (copy it exactly). Each choice is a short phrase of 1-12 words (100 characters at most), all in the same form and about the same length. Do not pad or lengthen an option to make it sound more complete. The correct choice must never be the longest one. Wrong choices are real concepts from the same lesson, plausible but clearly wrong for the item. Do not put letters such as \"A.\" in front of choices.\n` +
    `- tf: a single statement (not a question), answer true or false; about half must be false, each changing exactly one fact.\n` +
    `- id: one short answer (1-4 words), up to 3 accepted spellings in \"answer\".\n` +
    `- en: the question asks for 2-4 specific items; \"answer\" lists exactly those items, 1-3 words each.\n` +
    `- Cover the entire lesson from beginning to end. Use every paragraph and section. Ask about each distinct fact, definition, example, number, person, process, or relationship before testing the same fact again.\n` +
    `- If the lesson has fewer distinct facts than the requested count, reword an existing question with a different sentence structure and keep the same answer. Never send the same question twice.\n` +
    `- Never mention the handout, lesson, notes, text, reading, module, or source in the question or choices. Never write \"According to the handout\", \"Based from the handout\", \"Based on the handout\", \"From the lesson\", \"In the text\", or anything similar. Ask the content directly.\n` +
    `- Do not use \"all of the above\", \"none of the above\", \"both A and B\" or joke options.\n` +
    `- Never use generic instruction stems such as \"Which choice is correct?\", \"Select the best answer\", \"Choose the correct option\", \"Identify the term\", \"What is the term?\", \"State whether...\", \"Mark this...\", \"Complete the sentence\", or \"Fill in the blank\". Ask the content directly.\n` +
    `- Never write \"Which is the correct answer?\", \"What answer is the best?\", \"Pick an answer suited in this question\", \"Which answer is correct?\", or any other prompt that only asks the student to choose an option. Name the fact being tested.\n` +
    `- Do not start with \"Based from this sentence\", \"In this sentence\", \"Make the sentence full\", or any reference to the sentence, statement, passage, or text.\n\n` +
    `LESSON TITLE: ${lesson.title}\n\nLESSON TEXT:\n${lesson.text}`
}

async function doQuestions(lesson: Lesson, count: number, types: QType[]): Promise<Record<string, unknown>> {
  if (MOCK) return mockQuestions(lesson, count, types)

  const raw = await chat([
    { role: 'system', content: SYSTEM },
    {
      role: 'user',
      content: TEST_STYLE ? testPrompt(lesson, count, types) : classicPrompt(lesson, count, types),
    },
  ], TEST_STYLE ? Math.min(4000, 380 * count + 500) : Math.min(3500, 220 * count + 400))

  const data = parseJsonLoose(raw)
  const list = Array.isArray(data?.questions) ? (data!.questions as unknown[]) : []
  const rows = normalizeAll(list, types, count)
  if (!rows.length) throw new Error('model returned no usable questions')
  return { questions: rows, requested: count, truncated: lesson.truncated }
}

function rewordPrompt(lesson: Lesson, count: number, types: QType[], originals: Row[]): string {
  const lines = originals.slice(0, 40).map((q, i) => {
    const answer = q.type === 'mc'
      ? q.choices[0]
      : q.type === 'tf'
        ? (q.answer ? 'True' : 'False')
        : Array.isArray(q.answer) ? q.answer.join(', ') : String(q.answer ?? '')
    return `${i + 1}. [${q.type}] ${q.prompt} | answer: ${answer}`
  }).join('\n')
  return `Rewrite ${count} quiz questions from this lesson so each one asks the same fact in a genuinely different way.\n\n` +
    `${languageRule(lesson)}\n` +
    `Allowed types: ${types.join(', ')}. Return ONLY these types.\n` +
    `Return JSON exactly like this:\n` +
    `{"questions":[` +
    `{"type":"mc","prompt":"...","choices":["correct answer","wrong","wrong","wrong"],"answer":"correct answer","topic":"..."},` +
    `{"type":"tf","prompt":"...","answer":true,"topic":"..."},` +
    `{"type":"id","prompt":"...","answer":["accepted answer"],"topic":"..."},` +
    `{"type":"en","prompt":"Name the two ...","answer":["item one","item two"],"topic":"..."}]}\n\n` +
    `Rules:\n` +
    `- Keep the same answer and the same fact as the original. Do not invent new facts.\n` +
    `- Use a different sentence structure from the original. A prefix such as "Which choice is correct?" is NOT a reword.\n` +
    `- Every prompt must be a complete question that ends with a question mark. Do not send a fragment or a statement.\n` +
    `- Never use generic instruction stems such as "Which choice is correct?", "Select the best answer", "Choose the correct option", "Identify the term", "What is the term?", "State whether...", "Mark this...", "Complete the sentence", or "Fill in the blank". Ask the content directly.\n` +
    `- Never write "Which is the correct answer?", "What answer is the best?", "Pick an answer suited in this question", or any other prompt that only asks the student to choose an option. Name the fact being tested.\n` +
    `- Do not mention the sentence, statement, passage, text, handout, lesson, notes, reading, module, or source.\n` +
    `- Use the whole lesson. If a fact is not in the originals, prefer a fact from a different part of the lesson before reusing one.\n` +
    `- mc: exactly 4 choices, only one correct, "answer" must be one of the choices. Keep choices short (1-3 words) and the correct choice must not be the longest.\n` +
    `- tf: one short statement, answer true or false.\n` +
    `- id: one short answer (1-4 words).\n` +
    `- en: ask for 2-4 specific items; list exactly those items in "answer".\n\n` +
    `ORIGINAL QUESTIONS:\n${lines}\n\n` +
    `LESSON TITLE: ${lesson.title}\n\nLESSON TEXT:\n${lesson.text}`
}

function incomingQuestions(raw: unknown): Row[] {
  if (!Array.isArray(raw)) return []
  const out: Row[] = []
  for (const item of raw.slice(0, 40)) {
    const o = (item ?? {}) as Record<string, unknown>
    const type = String(o.type ?? o.t ?? '').toLowerCase() as QType
    if (!TYPES.includes(type)) continue
    const prompt = clean(stripMetaReference(String(o.prompt ?? o.q ?? '')), PROMPT_MAX)
    if (prompt.length < 8 || isGenericPrompt(prompt)) continue
    const answer = o.answer ?? o.c ?? o.a
    if (type === 'mc') {
      const choices = Array.isArray(o.choices) ? o.choices : (Array.isArray(o.a) ? o.a : [])
      const cleanChoices = choices.map((c) => clean(String(c), CHOICE_MAX + 20)).filter(Boolean).slice(0, 4)
      if (cleanChoices.length < 2) continue
      out.push({ type, prompt, choices: cleanChoices, answer: cleanChoices[0], topic: clean(String(o.topic ?? ''), 60) })
    } else if (type === 'tf') {
      out.push({ type, prompt, choices: [], answer: !!answer, topic: clean(String(o.topic ?? ''), 60) })
    } else {
      const list = Array.isArray(answer) ? answer.map((a) => clean(String(a), 60)).filter(Boolean) : [clean(String(answer ?? ''), 60)].filter(Boolean)
      if (!list.length) continue
      out.push({ type, prompt, choices: [], answer: list, topic: clean(String(o.topic ?? ''), 60) })
    }
  }
  return out
}

async function doReword(lesson: Lesson, count: number, types: QType[], raw: unknown): Promise<Record<string, unknown>> {
  const originals = incomingQuestions(raw)
  if (!originals.length) throw new Error('no original questions')
  if (MOCK) return { questions: originals.slice(0, count), requested: count, reworded: true }
  const rawReply = await chat([
    { role: 'system', content: SYSTEM },
    { role: 'user', content: rewordPrompt(lesson, count, types, originals) },
  ], Math.min(3500, 260 * count + 500))
  const data = parseJsonLoose(rawReply)
  const list = Array.isArray(data?.questions) ? (data!.questions as unknown[]) : []
  const rows = normalizeAll(list, types, count).filter((q) => /\?\s*$/.test(q.prompt))
  if (!rows.length) throw new Error('model returned no usable questions')
  return { questions: rows, requested: count, reworded: true }
}

async function doAsk(lesson: Lesson, question: string): Promise<Record<string, unknown>> {
  const qText = clean(question, 400)
  if (qText.length < 3) throw new Error('empty question')
  if (MOCK) return mockAsk(lesson, qText)

  const raw = await chat([
    { role: 'system', content: SYSTEM },
    {
      role: 'user',
      content: `Answer the student's question using only this lesson.\n\n` +
        `Return JSON: {"answer":"the full explanation, 3-7 paragraphs separated by \\n\\n","sources":["short quote from the lesson"]}\n` +
        `Explain it properly: define the key terms in the lesson, walk through the reasoning or the steps in order, say why the wrong idea is wrong, and finish with one short example or memory hook. Plain words a Grade 12 student reads once and understands. Do not summarise to two sentences and do not stop mid-sentence.\n` +
        `If the lesson does not cover it, answer exactly: "That is not in your notes for this lesson." and leave sources empty.\n\n` +
        `QUESTION: ${qText}\n\nLESSON TITLE: ${lesson.title}\n\nLESSON TEXT:\n${lesson.text}`,
    },
  ], 2000)

  const data = parseJsonLoose(raw)
  const answer = cleanProse(String(data?.answer ?? ''), 6000)
  if (!answer) throw new Error('model returned no answer')
  const sources = Array.isArray(data?.sources)
    ? (data!.sources as unknown[]).map((s) => clean(String(s), 260)).filter(Boolean).slice(0, 3)
    : []
  return { answer, sources, question: qText }
}

/* ---------------- validation ---------------- */

/* Prose keeps its paragraph breaks (the reader splits on blank lines), while
   the terse single-line fields still go through clean(). */
function cleanProse(s: string, max: number): string {
  return String(s ?? '')
    .replace(/\r\n?/g, '\n')
    .replace(/[ \t]+/g, ' ')
    .replace(/\n{3,}/g, '\n\n')
    .split('\n').map((l) => l.trim()).join('\n')
    .trim()
    .slice(0, max)
}

function clean(s: string, max: number): string {
  return String(s ?? '').replace(/\s+/g, ' ').trim().slice(0, max)
}

function pickTypes(raw: unknown): QType[] {
  const list = Array.isArray(raw) ? raw.map((t) => String(t)) : []
  const picked = list.filter((t): t is QType => (TYPES as readonly string[]).includes(t))
  return picked.length ? Array.from(new Set(picked)) : (TEST_STYLE ? ['mc'] : ['mc', 'tf'])
}

type Row = {
  type: QType
  prompt: string
  choices: string[]
  answer: unknown
  topic: string
}

const GENERIC_STEM = /^(?:(?:which|what)\s+(?:is|are)\s+(?:the\s+)?(?:correct|best|right|most\s+appropriate|most\s+suitable|appropriate|suitable|suited)\s+(?:answer|option|choice|response)(?:\s+(?:to|for)\s+(?:this|the)\s+question)?|(?:which|what)\s+(?:answer|option|choice|response)\s+(?:is|are)\s+(?:the\s+)?(?:correct|best|right|most\s+appropriate|most\s+suitable|appropriate|suitable|suited)(?:\s+(?:to|for)\s+(?:this|the)\s+question)?|(?:pick|choose|select)\s+(?:an?|the)?\s*(?:correct|best|right|most\s+appropriate|most\s+suitable|appropriate|suitable|suited)?\s*(?:answer|option|choice|response)(?:\s+(?:that|which|is|are|suited?|suitable|appropriate|best|correct|right|fits?|suits?|suit|to|in|for|from|among|given|provided|below|above|this|the|question|following|options?|choices?))*|(?:identify|state|give|name)\s+(?:the\s+)?(?:correct|best|right|appropriate|suitable|suited)\s+(?:answer|option|choice|response)|(?:answer|respond\s+to)\s+(?:the\s+following|this)(?:\s+question)?|(?:what|which)\s+(?:is|are)\s+(?:the\s+)?(?:answer|correct\s+answer)(?:\s+(?:to|for)\s+(?:this|the)\s+question)?|(?:identify|name|state|give|write|supply|select|choose|pick|answer|list)\s+(?:the|this)?\s*(?:missing|correct|best)?\s*(?:term|word|answer|option|choice|item|items|terms|words)|(?:which|what)\s+(?:term|word|option|choice|answer)\s+(?:correctly\s+)?(?:completes|fits|is\s+missing|is\s+correct|is\s+the\s+answer)(?:\s+(?:this|that|it|the)(?:\s+(?:sentence|statement|question|passage))?)?|(?:complete|finish|fill(?:\s+in)?)\s+(?:the\s+)?blank|(?:true\s+or\s+false|tama\s+ba\s+o\s+mali))\b/i

function isGenericPrompt(text: string): boolean {
  const t = String(text ?? '').replace(/\s+/g, ' ').trim()
  if (!GENERIC_STEM.test(t)) return false
  const rest = t.replace(GENERIC_STEM, '').replace(/^[\s:;,.!?—–-]+/, '').trim()
  return !rest || /^(?:question|answer|option|choice|response|following|below|above|please|the|this|that|it|is|are|best|correct|right|appropriate|suitable|suited)[\s?.!]*$/i.test(rest)
}

const DUP_STOP = new Set(('the a an is are was were what which who whom whose when where why how of to in on for with from by as that this these those it its be been being does do did can could should would will has have had').split(' '))
function dupTokens(text: string): string[] {
  const words = String(text ?? '').toLowerCase().match(/[a-z0-9]{3,}/g) ?? []
  return Array.from(new Set(words.filter((w) => !DUP_STOP.has(w))))
}
function jaccard(a: string[], b: string[]): number {
  if (!a.length || !b.length) return 0
  const set = new Set(a)
  let inter = 0
  b.forEach((w) => { if (set.has(w)) inter++ })
  return inter / (a.length + b.length - inter)
}
function rowAnswer(row: Row): string {
  if (row.type === 'mc') return String(row.choices[0] ?? '').toLowerCase()
  if (row.type === 'tf') return row.answer ? 'true' : 'false'
  return Array.isArray(row.answer) ? row.answer.join(' ').toLowerCase() : String(row.answer ?? '').toLowerCase()
}
function nearDuplicate(a: Row, b: Row): boolean {
  const ka = a.prompt.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim()
  const kb = b.prompt.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim()
  if (ka === kb) return true
  const ta = dupTokens(a.prompt), tb = dupTokens(b.prompt)
  const pj = jaccard(ta, tb)
  if (pj >= 0.78) return true
  const aa = rowAnswer(a), ab = rowAnswer(b)
  return !!(aa && aa === ab && pj >= 0.45)
}

function normalizeAll(raw: unknown[], types: QType[], count: number): Row[] {
  const out: Row[] = []
  for (const item of raw) {
    const row = normalizeQuestion(item, types)
    if (!row) continue
    if (out.some((kept) => nearDuplicate(row, kept))) continue
    out.push(row)
    if (out.length >= count) break
  }
  return out
}

function stripMetaReference(text: string): string {
  const raw = String(text ?? '').trim()
  let out = raw
  if (GENERIC_STEM.test(raw)) {
    const rest = raw.replace(GENERIC_STEM, '').replace(/^[\s:;,.!?—–-]+/, '').trim()
    if (!/^(?:to|for|of|about|on|in|regarding|concerning)\b/i.test(rest) || /^(?:to|for)\s+(?:this|the)\s+question\s*[?.!]*$/i.test(rest)) out = rest
  }
  out = out
    .replace(/^\s*(?:according to|based (?:from|on)|base (?:from|on)|from|in|using|given|as (?:discussed|presented|shown|stated) in)\s+(?:this|the|the given|the following)?\s*(?:handout|lesson|notes?|text|reading|module|material|source|sentence|statement|passage|paragraph|selection|quote)(?:['’]s)?(?:\s+(?:comparison|description|discussion|explanation|definition|statement))?\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:which|what)\s+(?:choice|option|answer|response)\s+(?:is|are)\s+(?:the\s+)?(?:correct|best|right|true)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:select|choose|pick)\s+(?:the\s+)?(?:best|correct|right|appropriate|most\s+appropriate)\s+(?:answer|option|choice|response)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:which|what)\s+of\s+(?:these|the\s+following)\s+(?:is|are)\s+(?:the\s+)?(?:correct|best|right|true)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:identify|name|state|give)\s+(?:the\s+)?(?:correct|best|right)\s+(?:answer|option|choice|term|word)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:answer|respond\s+to)\s+(?:the\s+following|this)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:make|complete|finish|fill(?:\s+in)?|supply|write)\s+(?:the|this)?\s*(?:sentence|statement|passage|paragraph)\s*(?:full|complete)?\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:identify|name|find|state|give|write|supply|select|choose|pick|answer|list)\s+(?:the|this)?\s*(?:missing|correct|best)?\s*(?:term|word|answer|option|choice|item|items|terms|words)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:which|what)\s+(?:term|word|option|choice|answer)\s+(?:correctly\s+)?(?:completes|fits|is\s+missing|is\s+correct|is\s+the\s+answer)\b(?:\s+(?:this|that|it|the)(?:\s+(?:sentence|statement|question|passage))?)?\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:what|which)\s+(?:term|word|concept|idea|item)\s+(?:is|are)\s+(?:being\s+)?(?:described|defined|referred\s+to|shown|meant)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:what|which)\s+(?:is|are)\s+(?:the\s+)?(?:term|word|answer|correct\s+answer)\s*(?:being\s+)?(?:described|defined|asked\s+for)?\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:is|are)\s+(?:this|the)\s+(?:statement|sentence|answer)\s+(?:true|correct|right)\s*(?:or\s+(?:false|wrong))?\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:mark|check|judge|decide)\s+(?:this|the)\s+(?:statement|sentence|answer)\s+(?:as\s+)?(?:true|false|correct|wrong|right)(?:\s+or\s+(?:false|wrong|true|correct))?\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:judge|check|mark|decide)\s+(?:this|the)\s+(?:statement|sentence|answer)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:is|are)\s+(?:this|that|it)\s+(?:correct|right|true|false|wrong)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:what|which)\s+(?:is|are)\s+(?:the\s+)?(?:missing|correct|best)\s+(?:term|word|answer|option|choice|item|items|terms|words)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:complete|finish|fill(?:\s+in)?)\s+(?:the\s+)?blank\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:determine|state|decide|check|mark|judge)\s+(?:whether|if)\s+(?:this|the|it)?\s*(?:statement|sentence|answer)?\s*(?:is\s+)?(?:true|correct|right)\s*(?:or\s+(?:false|wrong))?\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/^\s*(?:true\s+or\s+false|tama\s+ba\s+o\s+mali)\b\s*[.,;:!?—–-]*\s*/i, '')
    .replace(/\b(?:according to|based (?:from|on)|base (?:from|on))\s+(?:this|the)\s+(?:sentence|statement|passage|paragraph|text|reading|handout|lesson)\b\s*[.,;:!?—–-]*\s*/ig, '')
    .trim()
  if (out && /^[a-z]/.test(out)) out = out[0].toUpperCase() + out.slice(1)
  return out
}

function normalizeQuestion(raw: unknown, types: QType[]): Row | null {
  const o = (raw ?? {}) as Record<string, unknown>
  const type = String(o.type ?? '').toLowerCase() as QType
  if (!types.includes(type)) return null
  /* Short on purpose: a phone screen shows the prompt in a few lines. */
  const prompt = clean(stripMetaReference(String(o.prompt ?? '')), PROMPT_MAX)
  if (prompt.length < 8 || isGenericPrompt(prompt)) return null
  const topic = clean(String(o.topic ?? ''), 60)

  if (type === 'mc') {
    const given = Array.isArray(o.choices)
      ? (o.choices as unknown[]).map((c) => clean(String(c), CHOICE_MAX + 20)).filter(Boolean)
      : []
    /* Choices should be 1-3 words; anything much longer is rejected rather
       than cut, because a cut answer reads as a different answer. */
    if (given.some((c) => c.length > CHOICE_MAX + 4)) return null
    const choices = given.map((c) => clean(c, CHOICE_MAX))
    const uniq: string[] = []
    for (const c of choices) {
      if (!uniq.some((u) => u.toLowerCase() === c.toLowerCase())) uniq.push(c)
    }
    if (uniq.length !== 4) return null
    const answer = clean(String(o.answer ?? ''), CHOICE_MAX + 20)
    const correct = uniq.find((c) => c.toLowerCase() === answer.toLowerCase())
    if (!correct) return null
    /* The longest option is the giveaway students learn to pick. */
    const others = uniq.filter((c) => c !== correct)
    const maxOther = Math.max(...others.map((c) => c.length))
    if (correct.length > maxOther + (TEST_STYLE ? 10 : 6)) return null
    /* The game treats a[0] as the correct option. */
    return { type, prompt, choices: [correct, ...others], answer: null, topic }
  }

  if (type === 'tf') {
    const bool = typeof o.answer === 'boolean'
      ? o.answer
      : /^(true|yes|1)$/i.test(String(o.answer ?? '').trim())
    return { type, prompt, choices: [], answer: bool, topic }
  }

  const answers = Array.isArray(o.answer)
    ? (o.answer as unknown[]).map((a) => clean(String(a), 60)).filter(Boolean)
    : [clean(String(o.answer ?? ''), 60)].filter(Boolean)
  const cap = type === 'id' ? 40 : 30
  if (answers.some((a) => a.length > cap)) return null
  const uniq = Array.from(new Set(answers.map((a) => a.toLowerCase())))
  if (type === 'id') {
    if (!uniq.length || uniq.length > 3) return null
    return { type, prompt, choices: [], answer: uniq, topic }
  }
  if (uniq.length < 2 || uniq.length > 4) return null
  return { type, prompt, choices: [], answer: uniq, topic }
}

/* ---------------- demo ("mock") mode ----------------
   No model is called. These rules make plausible-looking questions from
   the student's own text so the upload -> save -> generate -> play path
   can be tested end to end. The response says mode:"demo" and the app
   labels every card "Demo AI". */

const STOP = new Set(('about above after again against almost along also although always among another answer ' +
  'around because been before being below between both cannot could does doing down during each either ' +
  'every first from further have having here into itself just last many might more most much must ' +
  'never only other ought over same should since some such than that their them then there these ' +
  'they this those through under until very were what when where which while will with would your ' +
  'yours about above across actually also because before being between could different every example ' +
  'following however important includes including information mainly might other people please ' +
  'process really school should simple simply something sometimes student students teacher their ' +
  'there these thing things those through usually various which while within without').split(' '))

function sentences(text: string): string[] {
  return text
    .replace(/\s+/g, ' ')
    .split(/(?<=[.!?])\s+/)
    .map((s) => s.trim())
    .filter((s) => s.length >= 45 && s.length <= 260 && /[a-zA-Z]{4}/.test(s))
}

function terms(text: string): string[] {
  const freq = new Map<string, number>()
  for (const m of text.matchAll(/\b[A-Za-z][A-Za-z-]{4,}\b/g)) {
    const w = m[0]
    const key = w.toLowerCase()
    if (STOP.has(key)) continue
    freq.set(w, (freq.get(w) ?? 0) + (w[0] === w[0].toUpperCase() ? 2 : 1))
  }
  return [...freq.entries()]
    .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
    .map(([w]) => w)
}

/* A short window around the blank, so demo prompts stay phone-sized instead
   of copying a whole 200-character sentence. */
function blankSnippet(sent: string, target: string, max = 90): string {
  const at = sent.toLowerCase().indexOf(target.toLowerCase())
  const blanked = at >= 0 ? sent.slice(0, at) + '_____' + sent.slice(at + target.length) : sent
  if (blanked.length <= max) return blanked
  const b = blanked.indexOf('_____')
  const start = Math.max(0, Math.min(b - 24, blanked.length - max))
  return (start > 0 ? '…' : '') + blanked.slice(start, start + max).trim() +
    (start + max < blanked.length ? '…' : '')
}

function mockSummary(lesson: Lesson): Record<string, unknown> {
  const sents = sentences(lesson.text)
  const top = terms(lesson.text).slice(0, 6)
  return {
    summary: (sents.slice(0, 3).join(' ') || clean(lesson.text, 600)).slice(0, 1200),
    key_points: sents.slice(0, 5).map((x) => clean(x, 150)),
    key_terms: top.map((t) => ({ term: t, definition: 'Key term that appears in your notes.' })),
    demo: true,
    note: 'Demo mode: this summary is the first sentences of your notes, not a model output.',
    truncated: lesson.truncated,
  }
}

function mockQuestions(lesson: Lesson, count: number, types: QType[]): Record<string, unknown> {
  const sents = sentences(lesson.text)
  const vocab = terms(lesson.text).filter((t) => t.length >= 5)
  const localize = lessonLanguage(lesson) !== 'English'
  const T = (en: string, fil: string) => localize ? fil : en
  if (!sents.length || vocab.length < 5) {
    throw new Error('the text is too short to build questions')
  }
  const rows: Row[] = []
  for (let i = 0; i < count; i++) {
    const type = types[i % types.length]
    const sent = sents[i % sents.length]
    const words = sent.match(/\b[A-Za-z][A-Za-z-]{4,}\b/g) ?? []
    const inSent = words.filter((w) => vocab.some((v) => v.toLowerCase() === w.toLowerCase()))
    const target = inSent[0] ?? words[0] ?? vocab[i % vocab.length]
    const distractors = vocab.filter((v) => v.toLowerCase() !== target.toLowerCase()).slice(i, i + 3)
    while (distractors.length < 3) distractors.push(vocab[(i + distractors.length + 3) % vocab.length])

    if (type === 'mc') {
      rows.push({
        type, prompt: T('Fill in: ', 'Punan ang patlang: ') + blankSnippet(sent, target),
        choices: [target, ...distractors.slice(0, 3)], answer: null, topic: lesson.title,
      })
    } else if (type === 'tf') {
      const makeFalse = i % 2 === 1
      rows.push({
        type,
        prompt: makeFalse ? T('Not true: ', 'Hindi tama: ') + clean(sent, 100) : clean(sent, 110),
        choices: [], answer: !makeFalse, topic: lesson.title,
      })
    } else if (type === 'id') {
      rows.push({
        type, prompt: T('Missing word: ', 'Nawawalang salita: ') + blankSnippet(sent, target),
        choices: [], answer: [target], topic: lesson.title,
      })
    } else {
      const pair = vocab.filter((v) => v !== target).slice(i, i + 2)
      while (pair.length < 2) pair.push(vocab[(i + pair.length + 1) % vocab.length])
      rows.push({
        type, prompt: T('Name two key terms used in this lesson. (Hint: one starts with "' + pair[0][0] + '".)', 'Magbigay ng dalawang mahalagang termino sa aralin. (Hint: nagsisimula ang isa sa "' + pair[0][0] + '".)'),
        choices: [], answer: pair.map((p) => p.toLowerCase()), topic: lesson.title,
      })
    }
  }
  return {
    questions: rows.slice(0, count),
    requested: count,
    demo: true,
    note: 'Demo mode: questions are built from your text with simple rules, not by a model.',
    truncated: lesson.truncated,
  }
}

function mockAsk(lesson: Lesson, question: string): Record<string, unknown> {
  const keys = (question.toLowerCase().match(/[a-z]{4,}/g) ?? []).filter((w) => !STOP.has(w))
  const sents = sentences(lesson.text)
  const hits = sents.filter((s) => {
    const l = s.toLowerCase()
    return keys.some((k) => l.includes(k))
  })
  return {
    answer: hits.length
      ? hits.slice(0, 3).join(' ')
      : 'That is not in your notes for this lesson.',
    sources: hits.slice(0, 3),
    question,
    demo: true,
    note: 'Demo mode: keyword search in your notes, not a model answer.',
  }
}
