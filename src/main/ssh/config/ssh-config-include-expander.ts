import { existsSync, globSync, readFileSync, realpathSync, statSync, type Stats } from 'node:fs'
import { homedir, hostname, userInfo } from 'node:os'
import { posix, win32 } from 'node:path'
import { compareCodePoints } from '../../../shared/sidebar-list/sorting/text-order'
import { parseSshConfigDirective, splitOpenSshArguments } from './ssh-config-arguments'

type PathApi = typeof posix | typeof win32

export type IncludeExpansionContext = {
  cache: Map<string, string>
  home: string
  pathApi: PathApi
  rootDir: string
  shortHostname: string
  uid?: string
  username: string
}

export const MAX_INCLUDE_GLOB_MATCHES = 256
const MAX_INCLUDE_FILE_BYTES = 1024 * 1024
const TARGET_DEPENDENT_INCLUDE_TOKENS = new Set(['h', 'n', 'p', 'r', 'j', 'k', 'C'])

export function expandSshConfigIncludes(configPath: string): string {
  return expandSshConfigFile(configPath, createIncludeExpansionContext(configPath), []).join('\n')
}

export function createIncludeExpansionContext(configPath: string): IncludeExpansionContext {
  const pathApi = getPathApi(configPath)
  const localHostname = hostname()
  return {
    cache: new Map(),
    home: homedir(),
    pathApi,
    rootDir: pathApi.dirname(configPath),
    shortHostname: localHostname.split('.')[0] || localHostname,
    uid: getCurrentUid(),
    username: getCurrentUser()
  }
}

function expandSshConfigFile(
  filePath: string,
  context: IncludeExpansionContext,
  activeStack: string[],
  enclosingBlock = 'Host *'
): string[] {
  const canonicalPath = getCanonicalPath(filePath)
  if (!canonicalPath || activeStack.includes(canonicalPath)) {
    return []
  }

  const rawContent = readCachedFile(canonicalPath, context)
  if (rawContent === null) {
    return []
  }

  const expandedLines: string[] = []
  const nextStack = [...activeStack, canonicalPath]
  let currentBlock = enclosingBlock

  for (const line of rawContent.split(/\r?\n/)) {
    const directive = parseSshConfigDirective(line)
    if (directive?.key !== 'include') {
      if (directive?.key === 'host' || directive?.key === 'match') {
        currentBlock = line
      }
      expandedLines.push(line)
      continue
    }

    // Why: OpenSSH reads every included file, and the lines after the Include, in the enclosing
    // Host/Match block (readconf.c restores activep), so no file's options may attach to the
    // last Host of the file before it.
    for (const includeArg of splitOpenSshArguments(directive.rawValue)) {
      for (const matchedPath of resolveIncludePaths(includeArg, context)) {
        const includedLines = expandSshConfigFile(matchedPath, context, nextStack, currentBlock)
        if (includedLines.length > 0) {
          appendExpandedLines(expandedLines, includedLines)
          expandedLines.push(currentBlock)
        }
      }
    }
  }

  return expandedLines
}

export function appendExpandedLines(target: string[], lines: readonly string[]): void {
  // Avoid spreading user-controlled Include lines; large files can exceed JavaScript argument limits.
  for (const line of lines) {
    target.push(line)
  }
}

function readCachedFile(filePath: string, context: IncludeExpansionContext): string | null {
  const cached = context.cache.get(filePath)
  if (cached !== undefined) {
    return cached
  }

  if (!isReadableRegularFile(filePath)) {
    return null
  }

  try {
    const content = readFileSync(filePath, 'utf-8')
    context.cache.set(filePath, content)
    return content
  } catch {
    return null
  }
}

function resolveIncludePaths(pattern: string, context: IncludeExpansionContext): string[] {
  const absolutePattern = resolveIncludePattern(pattern, context)
  if (absolutePattern === null) {
    return []
  }
  if (hasGlobPattern(absolutePattern)) {
    try {
      return limitIncludeGlobMatches(absolutePattern, globSync(absolutePattern))
    } catch {
      return []
    }
  }

  return existsSync(absolutePattern) ? [absolutePattern] : []
}

/** The absolute path or glob an Include argument names, or null when it cannot be known here. */
export function resolveIncludePattern(
  pattern: string,
  context: IncludeExpansionContext
): string | null {
  const withEnv = expandEnvironmentVariables(pattern)
  if (withEnv === null) {
    return null
  }

  const withTokens = expandIncludeTokens(withEnv, context)
  if (withTokens === null) {
    return null
  }

  return resolveIncludePatternPath(withTokens, context)
}

export function limitIncludeGlobMatches(absolutePattern: string, matches: string[]): string[] {
  // OpenSSH glob(3) orders matches bytewise, not by locale collation.
  const sorted = matches.sort(compareCodePoints)
  if (sorted.length > MAX_INCLUDE_GLOB_MATCHES) {
    console.warn(
      `[ssh] Include pattern "${absolutePattern}" matched ${sorted.length} files; processing first ${MAX_INCLUDE_GLOB_MATCHES}`
    )
    return sorted.slice(0, MAX_INCLUDE_GLOB_MATCHES)
  }
  return sorted
}

function expandEnvironmentVariables(input: string): string | null {
  let missing = false
  const expanded = input.replaceAll(/\$\{([^}]+)\}/g, (_, name: string) => {
    const value = process.env[name]
    if (value === undefined) {
      missing = true
      return ''
    }
    return value
  })

  return missing ? null : expanded
}

function expandIncludeTokens(input: string, context: IncludeExpansionContext): string | null {
  let output = ''

  for (let i = 0; i < input.length; i += 1) {
    const char = input[i]
    if (char !== '%') {
      output += char
      continue
    }

    const token = input[i + 1]
    if (!token) {
      output += char
      continue
    }

    if (token === '%') {
      output += '%'
      i += 1
      continue
    }

    if (TARGET_DEPENDENT_INCLUDE_TOKENS.has(token)) {
      return null
    }

    if (token === 'd') {
      output += context.home
      i += 1
      continue
    }

    if (token === 'u') {
      output += context.username
      i += 1
      continue
    }

    if (token === 'i') {
      if (!context.uid) {
        return null
      }
      output += context.uid
      i += 1
      continue
    }

    if (token === 'l') {
      output += hostname()
      i += 1
      continue
    }

    if (token === 'L') {
      output += context.shortHostname
      i += 1
      continue
    }

    output += `%${token}`
    i += 1
  }

  return output
}

function resolveIncludePatternPath(input: string, context: IncludeExpansionContext): string {
  const pathApi = context.pathApi
  if (input === '~') {
    return context.home
  }
  if (input.startsWith('~/') || input.startsWith('~\\')) {
    return pathApi.join(context.home, input.slice(2))
  }

  if (pathApi.isAbsolute(input)) {
    return pathApi.normalize(input)
  }

  return pathApi.normalize(pathApi.join(context.rootDir, input))
}

export function hasGlobPattern(input: string): boolean {
  return /[*?[]/.test(input)
}

function getCanonicalPath(filePath: string): string | null {
  try {
    return realpathSync.native(filePath)
  } catch {
    return null
  }
}

function isReadableRegularFile(filePath: string): boolean {
  try {
    return isIncludableFileStats(filePath, statSync(filePath))
  } catch {
    return false
  }
}

export function isIncludableFileStats(filePath: string, stats: Stats): boolean {
  if (!stats.isFile()) {
    console.warn(`[ssh] Skipping SSH config include "${filePath}": not a regular file`)
    return false
  }
  if (stats.size > MAX_INCLUDE_FILE_BYTES) {
    console.warn(
      `[ssh] Skipping SSH config include "${filePath}": size ${stats.size} exceeds ${MAX_INCLUDE_FILE_BYTES} bytes`
    )
    return false
  }
  return true
}

function getCurrentUid(): string | undefined {
  try {
    const info = userInfo()
    if (typeof info.uid === 'number' && info.uid >= 0) {
      return String(info.uid)
    }
  } catch {
    return undefined
  }

  if (typeof process.getuid === 'function') {
    try {
      return String(process.getuid())
    } catch {
      return undefined
    }
  }

  return undefined
}

function getCurrentUser(): string {
  try {
    const info = userInfo()
    if (info.username) {
      return info.username
    }
  } catch {
    // Fall back to environment variables below.
  }

  return process.env.USER ?? process.env.USERNAME ?? ''
}

function getPathApi(filePath: string): PathApi {
  return /^[a-zA-Z]:[\\/]/.test(filePath) || filePath.startsWith('\\\\') ? win32 : posix
}
