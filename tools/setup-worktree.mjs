import { execFileSync } from 'node:child_process'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../', import.meta.url))
const cache = name => join(root, '.worktree-cache', name)
const windows = process.platform === 'win32'

function run(directory, command, args, env) {
  execFileSync(command, args, {
    cwd: join(root, directory),
    stdio: 'inherit',
    env: { ...process.env, ...env },
  })
}

for (const directory of ['website', 'windows-wip']) {
  const args = ['ci', '--include=dev', '--no-audit', '--no-fund']
  run(directory, windows ? 'cmd.exe' : 'npm', windows ? ['/d', '/c', 'npm', ...args] : args, {
    npm_config_cache: cache('npm'),
    electron_config_cache: cache('electron'),
    ...(!windows && { ELECTRON_SKIP_BINARY_DOWNLOAD: '1' }),
  })
}

if (process.platform === 'darwin') {
  run('src', 'swift', [
    'package', '--force-resolved-versions', '--cache-path', cache('swift'),
    '--config-path', cache('config'), '--security-path', cache('security'), 'resolve',
  ], { CLANG_MODULE_CACHE_PATH: cache('clang'), GIT_TERMINAL_PROMPT: '0' })
} else if (windows) {
  run('windows', 'dotnet', ['restore', 'DroidProxy.slnx', '-p:Platform=x64'], {
    DOTNET_CLI_HOME: cache('dotnet'),
    NUGET_PACKAGES: cache('packages'),
    NUGET_HTTP_CACHE_PATH: cache('http'),
    NUGET_PLUGINS_CACHE_PATH: cache('plugins'),
    NUGET_SCRATCH: cache('scratch'),
  })
}
