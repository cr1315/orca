import { access, glob, readFile, realpath, stat } from 'node:fs/promises'
import { parseSshConfigDirective, splitOpenSshArguments } from './ssh-config-arguments'
import {
  appendExpandedLines,
  createIncludeExpansionContext,
  hasGlobPattern,
  isIncludableFileStats,
  limitIncludeGlobMatches,
  resolveIncludePattern,
  type IncludeExpansionContext
} from './ssh-config-include-expander'

// Event-loop twin of expandSshConfigIncludes: the same walk, with only the filesystem calls awaited.
export async function expandSshConfigIncludesAsync(configPath: string): Promise<string> {
  const lines = await expandSshConfigFile(configPath, createIncludeExpansionContext(configPath), [])
  return lines.join('\n')
}

async function expandSshConfigFile(
  filePath: string,
  context: IncludeExpansionContext,
  activeStack: string[],
  enclosingBlock = 'Host *'
): Promise<string[]> {
  const canonicalPath = await getCanonicalPath(filePath)
  if (!canonicalPath || activeStack.includes(canonicalPath)) {
    return []
  }

  const rawContent = await readCachedFile(canonicalPath, context)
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

    // Included files and the lines after the Include stay in the enclosing block, as in the sync walk.
    for (const includeArg of splitOpenSshArguments(directive.rawValue)) {
      for (const matchedPath of await resolveIncludePaths(includeArg, context)) {
        const includedLines = await expandSshConfigFile(
          matchedPath,
          context,
          nextStack,
          currentBlock
        )
        if (includedLines.length > 0) {
          appendExpandedLines(expandedLines, includedLines)
          expandedLines.push(currentBlock)
        }
      }
    }
  }

  return expandedLines
}

async function readCachedFile(
  filePath: string,
  context: IncludeExpansionContext
): Promise<string | null> {
  const cached = context.cache.get(filePath)
  if (cached !== undefined) {
    return cached
  }

  if (!(await isReadableRegularFile(filePath))) {
    return null
  }

  try {
    const content = await readFile(filePath, 'utf-8')
    context.cache.set(filePath, content)
    return content
  } catch {
    return null
  }
}

async function resolveIncludePaths(
  pattern: string,
  context: IncludeExpansionContext
): Promise<string[]> {
  const absolutePattern = resolveIncludePattern(pattern, context)
  if (absolutePattern === null) {
    return []
  }
  if (hasGlobPattern(absolutePattern)) {
    try {
      const matches: string[] = []
      for await (const match of glob(absolutePattern)) {
        matches.push(match)
      }
      return limitIncludeGlobMatches(absolutePattern, matches)
    } catch {
      return []
    }
  }

  return (await pathExists(absolutePattern)) ? [absolutePattern] : []
}

async function getCanonicalPath(filePath: string): Promise<string | null> {
  try {
    return await realpath(filePath)
  } catch {
    return null
  }
}

async function isReadableRegularFile(filePath: string): Promise<boolean> {
  try {
    return isIncludableFileStats(filePath, await stat(filePath))
  } catch {
    return false
  }
}

export async function pathExists(filePath: string): Promise<boolean> {
  try {
    await access(filePath)
    return true
  } catch {
    return false
  }
}
