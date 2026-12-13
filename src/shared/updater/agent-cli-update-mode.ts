export type AgentCliUpdateMode = 'off' | 'remind' | 'auto'

type Preferences = {
  checkAgentCliUpdates?: boolean
  agentCliUpdateMode?: unknown
  agentCliAutoUpdatePromptSeen?: boolean
}

export function resolveAgentCliUpdateMode(settings?: Preferences | null): AgentCliUpdateMode {
  if (settings?.checkAgentCliUpdates === false) {
    return 'off'
  }
  const mode = settings?.agentCliUpdateMode
  if (mode === 'auto' || mode === 'remind' || mode === 'off') {
    return mode
  }
  return settings?.checkAgentCliUpdates === true ? 'remind' : 'off'
}

export function needsAgentCliUpdateChoice(settings?: Preferences | null): boolean {
  return (
    !!settings &&
    settings.agentCliUpdateMode === undefined &&
    settings.checkAgentCliUpdates === undefined &&
    !settings.agentCliAutoUpdatePromptSeen
  )
}

export function shouldCheckAgentCliUpdates(settings: Preferences): boolean {
  return resolveAgentCliUpdateMode(settings) !== 'off' || needsAgentCliUpdateChoice(settings)
}

export function agentCliUpdateSettingsForMode(mode: AgentCliUpdateMode) {
  return { agentCliUpdateMode: mode, checkAgentCliUpdates: mode !== 'off' }
}

export type AgentCliAutoUpdateState = { agent: 'claude' } & (
  | { status: 'idle' }
  | { status: 'running' | 'succeeded'; targetVersion: string }
  | { status: 'failed'; targetVersion: string; detail: string }
)
