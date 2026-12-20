import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import type { SshTarget } from '../../../shared/remote-runtime/ssh/ssh-types'
import { sshConfigMayClaimAlias } from '../config/ssh-config-alias-claim'
import { parseSshConfig, parseSshConfigAliasClaims } from '../config/ssh-config-parser'
import { runSshG } from '../config/ssh-g-config-resolution'
import { appendSshTargetDestinationArgs } from '../system-transport/system-ssh-args'
import type { SshConfigHostLookupDeps } from '../targets/ssh-target-config-host-lookup'
import { resolveVsCodeSshAuthority } from './vscode-ssh-authority'

const dirs: string[] = []
afterEach(() => {
  for (const dir of dirs.splice(0)) {
    rmSync(dir, { recursive: true, force: true })
  }
})

// Real `ssh -G`, pinned to a scratch config for both the ssh2 and the system ssh view of a route.
function withConfig(text: string): SshConfigHostLookupDeps {
  const dir = mkdtempSync(join(tmpdir(), 'orca-vscode-authority-'))
  dirs.push(dir)
  const file = join(dir, 'config')
  writeFileSync(file, text)
  const claims = parseSshConfigAliasClaims(text)
  return {
    loadConfigHosts: () => parseSshConfig(text),
    resolvers: {
      config: (alias) => runSshG(['-F', file, '-G', '--', alias]),
      systemRoute: (target, options) => {
        const args = ['-F', file, '-G']
        appendSshTargetDestinationArgs(args, target, options)
        return runSshG(args)
      },
      aliasClaimed: (alias) => sshConfigMayClaimAlias(alias, claims)
    }
  }
}

const HOST_BLOCK = (name: string, port = 2222): string =>
  `Host ${name}\n  HostName 10.0.0.22\n  Port ${port}\n  User ray\n`

// The shape a synced Host takes after any edit in Settings: manual, alias kept, HostName resolved.
const editedConfigHost: SshTarget = {
  id: 'ssh-1',
  label: 'fod_cmo_dev',
  configHost: 'fod_cmo_dev',
  host: '10.0.0.22',
  port: 2222,
  username: 'ray',
  identityFile: '/keys/dev.pem',
  source: 'manual'
}

describe('resolveVsCodeSshAuthority', () => {
  it('names the ssh config Host only when it reaches where Orca connects', async () => {
    const deps = withConfig(HOST_BLOCK('fod_cmo_dev'))
    expect(await resolveVsCodeSshAuthority(editedConfigHost, deps)).toEqual({
      ok: true,
      authority: 'fod_cmo_dev'
    })
    expect(await resolveVsCodeSshAuthority({ ...editedConfigHost, port: 2223 }, deps)).toEqual({
      ok: false,
      reason: 'ssh-config-host-unresolved',
      host: '10.0.0.22',
      port: 2223,
      username: 'ray',
      cause: 'mismatch',
      configHost: 'fod_cmo_dev',
      differences: ['port']
    })
  })

  it('finds the one other Host with the same route when the saved one is gone or absent', async () => {
    const renamed = withConfig(HOST_BLOCK('fod-cmo-dev'))
    const synced: SshTarget = { ...editedConfigHost, source: 'ssh-config' }
    const typedIp: SshTarget = { ...editedConfigHost, configHost: '10.0.0.22' }
    for (const target of [synced, editedConfigHost, typedIp]) {
      expect(await resolveVsCodeSshAuthority(target, renamed)).toEqual({
        ok: true,
        authority: 'fod-cmo-dev'
      })
    }
    const twoNames = withConfig(`${HOST_BLOCK('fod-a')}${HOST_BLOCK('fod-b')}`)
    expect(await resolveVsCodeSshAuthority(typedIp, twoNames)).toMatchObject({
      reason: 'ssh-config-host-unresolved',
      cause: 'ambiguous',
      configHosts: ['fod-a', 'fod-b']
    })
  })
})
