import type { ExecutionHostId } from '../../execution-host/execution-host'
import type { BuiltInEditorId } from '../../editor/launch/open-in-applications'
import type { SshRouteField } from '../../remote-runtime/ssh/ssh-types'

export type ShellOpenExternalEditorRequest = {
  path: string
  /** Id of a persisted Open In application; main launches its saved command. */
  openInApplicationId?: string
  builtInEditorId?: BuiltInEditorId
  /** Legacy callers only; main accepts it solely when it equals a saved or built-in command. */
  command?: string
  connectionId?: string | null
  /** Host that owns `path`; main refuses unless it is `local`, a WSL host (Windows), or, with `connectionId`, that SSH host or a server running on it. */
  ownerHostId: ExecutionHostId
}

export type ShellOpenPathFailureReason =
  | 'not-absolute'
  | 'not-found'
  | 'launch-failed'
  | 'remote-runtime-unsupported'
  | 'ssh-target-not-found'
  | 'ssh-target-invalid'
  | 'ssh-alias-required'
  | 'ssh-config-host-unresolved'
  | 'remote-editor-unsupported'

/** No ssh config Host reaches where Orca connects, and the endpoint alone can't say which port to use. */
export type SshConfigHostUnresolvedResult = {
  ok: false
  reason: 'ssh-config-host-unresolved'
  host: string
  port: number
  username: string
} & (
  | { cause: 'missing' }
  | { cause: 'mismatch'; configHost: string; differences: SshRouteField[] }
  | { cause: 'ambiguous'; configHosts: string[] }
)

export type ShellOpenLocalPathFailureReason = Extract<
  ShellOpenPathFailureReason,
  'not-absolute' | 'not-found' | 'launch-failed' | 'remote-runtime-unsupported'
>

export type ShellOpenLocalPathResult =
  | { ok: true }
  | { ok: false; reason: ShellOpenLocalPathFailureReason }

export type ShellOpenExternalEditorResult =
  | { ok: true }
  | {
      ok: false
      reason: Exclude<
        ShellOpenPathFailureReason,
        'ssh-alias-required' | 'ssh-config-host-unresolved'
      >
    }
  | { ok: false; reason: 'ssh-alias-required'; host: string; port: number }
  | SshConfigHostUnresolvedResult

/**
 * Outcome of opening a linked local file. `open-in-editor`: main did not hand the file to the OS
 * because it is a script or launcher that is readable text; the caller shows it in Orca instead.
 */
export type ShellOpenFileResult = 'opened' | 'revealed' | 'open-in-editor' | 'failed'
