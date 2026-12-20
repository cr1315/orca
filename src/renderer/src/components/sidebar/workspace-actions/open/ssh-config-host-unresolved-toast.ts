import { toast } from 'sonner'
import { translate } from '@/i18n/i18n'
import type { SshRouteField } from '../../../../../../shared/remote-runtime/ssh/ssh-types'
import type { SshConfigHostUnresolvedResult } from '../../../../../../shared/shell/opening/shell-open-types'

// ssh_config keywords, so users can find them in their config; never translated.
const SSH_CONFIG_KEYWORDS: Record<SshRouteField, string> = {
  hostname: 'HostName',
  port: 'Port',
  user: 'User',
  proxy: 'ProxyCommand/ProxyJump'
}

export function showSshConfigHostUnresolvedToast(result: SshConfigHostUnresolvedResult): void {
  const host = result.host.includes(':') ? `[${result.host}]` : result.host
  const endpoint = `${result.username ? `${result.username}@` : ''}${host}:${result.port}`
  if (result.cause === 'mismatch') {
    toast.error(
      translate(
        'auto.components.sidebar.WorktreeOpenInMenu.sshConfigHostMismatch',
        'SSH config Host {{configHost}} does not match this host.',
        { configHost: result.configHost }
      ),
      {
        description:
          result.differences.length > 0
            ? translate(
                'auto.components.sidebar.WorktreeOpenInMenu.sshConfigHostMismatchDetail',
                'Its {{fields}} differ from {{endpoint}} in Orca. Make them match in your SSH config or in Orca, then try again.',
                {
                  fields: result.differences.map((field) => SSH_CONFIG_KEYWORDS[field]).join(', '),
                  endpoint
                }
              )
            : translate(
                'auto.components.sidebar.WorktreeOpenInMenu.sshConfigHostUnverifiedDetail',
                'Orca could not confirm that it reaches {{endpoint}}. Check that Host in your SSH config, then try again.',
                { endpoint }
              )
      }
    )
    return
  }
  if (result.cause === 'ambiguous') {
    toast.error(
      translate(
        'auto.components.sidebar.WorktreeOpenInMenu.sshConfigHostAmbiguous',
        'Several SSH config Hosts match this host.'
      ),
      {
        description: translate(
          'auto.components.sidebar.WorktreeOpenInMenu.sshConfigHostAmbiguousDetail',
          '{{configHosts}} all reach {{endpoint}}. Keep one Host for it in your SSH config, then try again.',
          { configHosts: result.configHosts.join(', '), endpoint }
        )
      }
    )
    return
  }
  toast.error(
    translate(
      'auto.components.sidebar.WorktreeOpenInMenu.sshConfigHostMissing',
      'No SSH config Host matches this host.'
    ),
    {
      description: translate(
        'auto.components.sidebar.WorktreeOpenInMenu.sshConfigHostMissingDetail',
        'This editor connects by SSH config Host name. Add a Host whose HostName, Port and User reach {{endpoint}}, then try again.',
        { endpoint }
      )
    }
  )
}
