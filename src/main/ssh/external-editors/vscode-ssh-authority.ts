import type { SshTarget } from '../../../shared/remote-runtime/ssh/ssh-types'
import type { SshConfigHostUnresolvedResult } from '../../../shared/shell/opening/shell-open-types'
import {
  findSshConfigHostForTarget,
  type SshConfigHostLookupDeps
} from '../targets/ssh-target-config-host-lookup'

type VsCodeSshAuthorityResult =
  | { ok: true; authority: string }
  | { ok: false; reason: 'ssh-target-invalid' }
  | SshConfigHostUnresolvedResult

export function isValidAuthorityPart(value: string, allowEmpty = false): boolean {
  return (
    (allowEmpty || value.trim().length > 0) &&
    !Array.from(value).some((character) => {
      const codePoint = character.codePointAt(0) ?? 0
      return codePoint <= 0x1f || codePoint === 0x7f
    })
  )
}

/** VS Code keys profiles and window state by authority, so prefer the ssh config Host name users open it with. */
export async function resolveVsCodeSshAuthority(
  target: SshTarget,
  deps?: SshConfigHostLookupDeps
): Promise<VsCodeSshAuthorityResult> {
  const lookup = await findSshConfigHostForTarget(target, deps)
  if (lookup.ok) {
    return isValidAuthorityPart(lookup.configHost)
      ? { ok: true, authority: lookup.configHost.trim() }
      : { ok: false, reason: 'ssh-target-invalid' }
  }

  const host = target.host.trim()
  const username = target.username.trim()
  if (
    !isValidAuthorityPart(target.host) ||
    !isValidAuthorityPart(target.username, true) ||
    !Number.isInteger(target.port) ||
    target.port < 1 ||
    target.port > 65_535
  ) {
    return { ok: false, reason: 'ssh-target-invalid' }
  }
  // The authority carries no port, so user@host would reach port 22.
  if (target.port !== 22) {
    return { ...lookup, reason: 'ssh-config-host-unresolved', host, port: target.port, username }
  }
  return { ok: true, authority: username ? `${username}@${host}` : host }
}
