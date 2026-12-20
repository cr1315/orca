import type { SshRouteField, SshTarget } from '../../../shared/remote-runtime/ssh/ssh-types'
import { normalizeSshConfigAlias } from '../../../shared/remote-runtime/ssh/ssh-config-alias'
import { mayUserSshConfigClaimAliasAsync } from '../config/ssh-config-alias-claim'
import {
  loadUserSshConfigAsync,
  sshConfigHostsToTargets,
  type SshConfigHost
} from '../config/ssh-config-parser'
import { isOpenSshConfigBackedTarget } from '../system-transport/system-ssh-args'
import { sshRouteKeyDifferences } from './ssh-target-identity'
import { resolveSshRouteKeysAsync, type SshRouteResolvers } from './ssh-target-route-resolution'

export type SshConfigHostLookup =
  | { ok: true; configHost: string }
  | { ok: false; cause: 'missing' }
  | { ok: false; cause: 'mismatch'; configHost: string; differences: SshRouteField[] }
  | { ok: false; cause: 'ambiguous'; configHosts: string[] }

export type SshConfigHostLookupDeps = {
  loadConfigHosts?: () => SshConfigHost[] | Promise<SshConfigHost[]>
  resolvers?: SshRouteResolvers
}

/**
 * The ssh config Host whose route is where Orca connects, for tools that take only a Host name.
 * Tries the target's own configHost first, then the one other Host with the same route.
 */
export async function findSshConfigHostForTarget(
  target: SshTarget,
  deps: SshConfigHostLookupDeps = {}
): Promise<SshConfigHostLookup> {
  const resolvers = deps.resolvers ?? {}
  const configHost = target.configHost?.trim() ?? ''
  const claimed =
    configHost !== '' &&
    (await (resolvers.aliasClaimed ?? mayUserSshConfigClaimAliasAsync)(configHost))
  // A config-backed target's route is its Host entry, so the entry still existing is the whole check.
  if (claimed && isOpenSshConfigBackedTarget(target)) {
    return { ok: true, configHost }
  }

  const targetKey = await resolveTargetRouteKey(target, resolvers)
  let differences: SshRouteField[] | null = null
  if (claimed) {
    const [entryKey = ''] = await resolveSshRouteKeysAsync(
      [configEntryTarget(configHost)],
      resolvers
    )
    if (targetKey && entryKey === targetKey) {
      return { ok: true, configHost }
    }
    differences = sshRouteKeyDifferences(targetKey, entryKey)
  }

  if (targetKey) {
    const ownAlias = normalizeSshConfigAlias(configHost)
    const candidates = sshConfigHostsToTargets(
      await (deps.loadConfigHosts ?? loadUserSshConfigAsync)(),
      new Set()
    )
      .filter((candidate) => normalizeSshConfigAlias(candidate.configHost) !== ownAlias)
      .map((candidate) => ({ ...candidate, source: 'ssh-config' as const }))
    const keys = await resolveSshRouteKeysAsync(candidates, resolvers)
    const matches = candidates
      .filter((_, index) => keys[index] === targetKey)
      .map((candidate) => candidate.configHost ?? candidate.label)
    if (matches.length === 1) {
      return { ok: true, configHost: matches[0]! }
    }
    if (matches.length > 1) {
      return { ok: false, cause: 'ambiguous', configHosts: matches }
    }
  }

  return differences
    ? { ok: false, cause: 'mismatch', configHost, differences }
    : { ok: false, cause: 'missing' }
}

// A Host whose block is gone has no route of its own; its saved endpoint is still where it pointed.
async function resolveTargetRouteKey(
  target: SshTarget,
  resolvers: SshRouteResolvers
): Promise<string> {
  const [own = ''] = await resolveSshRouteKeysAsync([target], resolvers)
  if (own || !target.host.trim()) {
    return own
  }
  const savedEndpoint: SshTarget = {
    ...target,
    source: 'manual',
    configHost: target.host,
    label: target.host
  }
  const [saved = ''] = await resolveSshRouteKeysAsync([savedEndpoint], resolvers)
  return saved
}

// What `ssh <configHost>` alone resolves to; a config-backed route reads nothing else from the target.
function configEntryTarget(configHost: string): SshTarget {
  return {
    id: `ssh-config-entry:${configHost}`,
    label: configHost,
    configHost,
    host: configHost,
    port: 22,
    username: '',
    source: 'ssh-config'
  }
}
