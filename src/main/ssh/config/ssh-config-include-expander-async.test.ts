import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, expect, it } from 'vitest'
import { expandSshConfigIncludes } from './ssh-config-include-expander'
import { expandSshConfigIncludesAsync } from './ssh-config-include-expander-async'

const dirs: string[] = []
afterEach(() => {
  for (const dir of dirs.splice(0)) {
    rmSync(dir, { recursive: true, force: true })
  }
})

it('expands Includes exactly as the sync walk does', async () => {
  const root = mkdtempSync(join(tmpdir(), 'orca-include-twin-'))
  dirs.push(root)
  mkdirSync(join(root, 'conf.d'))
  mkdirSync(join(root, 'conf.d', 'not-a-file.conf'))
  writeFileSync(join(root, 'conf.d', 'b.conf'), 'Host b\n  HostName 10.0.0.2\n')
  // Relative Includes resolve from the top config's directory, not the including file's.
  writeFileSync(join(root, 'conf.d', 'a.conf'), 'Host a\n  HostName 10.0.0.1\nInclude nested\n')
  writeFileSync(join(root, 'nested'), 'Host nested\n  Port 2222\n')
  writeFileSync(
    join(root, 'config'),
    [
      'Host top',
      '  User ray',
      'Include conf.d/*.conf',
      'Include config',
      'Include missing ${ORCA_UNSET_INCLUDE_VAR}/x',
      `Include ${join(root, 'nested')}`,
      'Host last',
      ''
    ].join('\n')
  )

  const configPath = join(root, 'config')
  const expanded = expandSshConfigIncludes(configPath)
  expect(await expandSshConfigIncludesAsync(configPath)).toBe(expanded)
  expect(expanded.split('\n').filter((line) => line.startsWith('Host '))).toEqual([
    'Host top',
    'Host a',
    'Host nested',
    'Host a',
    'Host top',
    'Host b',
    'Host top',
    'Host nested',
    'Host top',
    'Host last'
  ])
})
