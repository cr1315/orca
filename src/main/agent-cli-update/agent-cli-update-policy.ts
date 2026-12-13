import {
  needsAgentCliUpdateChoice,
  resolveAgentCliUpdateMode
} from '../../shared/updater/agent-cli-update-mode'
import {
  getActivePolicyRefreshState,
  getActiveTeamCapabilities,
  isActiveManagedAuthBlocked
} from '../orca-profiles/cloud-auth/active-team-capabilities'
import { managesUpdates } from '../../shared/orca-profiles/orca-cloud-team-policy'
import type { AgentCliUpdateSettings } from './agent-cli-own-install'

export function policyAllowsUpdates(promptOnly = false): boolean {
  const state = getActivePolicyRefreshState()
  return (
    state !== 'member' &&
    (!promptOnly || state !== 'governed') &&
    !isActiveManagedAuthBlocked() &&
    !managesUpdates(getActiveTeamCapabilities()?.teamPolicy)
  )
}

export function canPromptForAgentCliUpdates(settings: AgentCliUpdateSettings): boolean {
  return needsAgentCliUpdateChoice(settings) && policyAllowsUpdates(true)
}

export function shouldCheckAgentCliUpdates(settings: AgentCliUpdateSettings): boolean {
  return resolveAgentCliUpdateMode(settings) !== 'off' || canPromptForAgentCliUpdates(settings)
}
