import type { Register, SessionRateLimit } from 'claude-code'
import type { EngineInterface } from 'claude-code'

function formatResetTime(iso: string | undefined): string | undefined {
  if (!iso) return undefined
  return new Date(iso).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
}

function formatUsage(rateLimits: readonly SessionRateLimit[]): string | undefined {
  const session = rateLimits.find(r => r.kind === 'five_hour')
  const week = rateLimits.find(r => r.kind === 'seven_day')

  const parts: string[] = []

  if (session) {
    parts.push(`Session ${session.percentUsed}%`)
    const resetsAt = formatResetTime(session.resetsAt)
    if (resetsAt) parts.push(`resets ${resetsAt}`)
  }

  if (week) {
    parts.push(`Week ${week.percentUsed}%`)
  }

  return parts.length > 0 ? parts.join('  ·  ') : undefined
}

const refresh = async ($: EngineInterface, rateLimits: readonly SessionRateLimit[]) => {
  try {
    const [model, cwd] = await Promise.all([$.session.model(), $.session.cwd()])
    const usage = formatUsage(rateLimits)
    $.ui.status([`${cwd} · ${model}`, usage].filter(Boolean).join('  ·  '))
  } catch {}
}

export const register: Register = on => {
  let lastRateLimits: readonly SessionRateLimit[] = []

  on('session.start', async ($, e, next) => {
    const result = await next(e)
    lastRateLimits = (await $.session.usage().catch(() => ({ rateLimits: [] as readonly SessionRateLimit[] }))).rateLimits
    await refresh($, lastRateLimits)
    return result
  })

  on('prompt.submit', async ($, e, next) => {
    const result = await next(e)
    await refresh($, lastRateLimits)
    return result
  })

  on('turn.complete', async ($, e, next) => {
    const result = await next(e)
    await refresh($, lastRateLimits)
    return result
  })

  on('session.measure', async ($, e, next) => {
    lastRateLimits = e.rateLimits
    await refresh($, lastRateLimits)
    return next(e)
  })
}
