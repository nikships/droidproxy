export const VERSION = '1.8.164'
export const GITHUB = 'https://github.com/anand-92/droidproxy'
export const RELEASES = `${GITHUB}/releases/latest`
export const ISSUES = `${GITHUB}/issues`
export const LICENSE = `${GITHUB}/blob/main/LICENSE`
export const CLIPROXY = 'https://github.com/router-for-me/CLIProxyAPI'
export const FACTORY = 'https://factory.ai'

export type Provider = {
  icon: string
  name: string
  lab: string
  note: string
  color: string
}

export const brandColor = {
  claude: '#D97757',
  chatgpt: '#74AA9C',
  gemini: '#4285F4',
  copilot: '#77B9FF',
  grok: '#1D9BF0',
} as const

export const providers: Provider[] = [
  { icon: '/assets/icon-claude.png', name: 'Claude', lab: 'Anthropic', note: 'Pro · Max', color: brandColor.claude },
  { icon: '/assets/icon-codex.png', name: 'ChatGPT', lab: 'OpenAI', note: 'Plus · Pro', color: brandColor.chatgpt },
  { icon: '/assets/icon-gemini.png', name: 'Antigravity', lab: 'Google', note: 'Subscription', color: brandColor.gemini },
  { icon: '/assets/icon-copilot.png', name: 'Copilot', lab: 'GitHub', note: '3 models', color: brandColor.copilot },
  { icon: '/assets/icon-grok.svg', name: 'Grok', lab: 'xAI', note: 'SuperGrok', color: brandColor.grok },
]

export type ModelRow = {
  icon: string
  name: string
  id: string
  levels: string[]
  max: string
  context?: string
  provider: string
  group: string
  color: string
}

export const models: ModelRow[] = [
  {
    icon: '/assets/icon-claude.png',
    name: 'Claude Fable 5.2',
    id: 'fable-5-2',
    levels: ['low', 'medium', 'high', 'xhigh', 'max'],
    max: '128,000',
    context: '1,000,000',
    provider: 'Anthropic',
    group: 'Claude',
    color: brandColor.claude,
  },
  {
    icon: '/assets/icon-claude.png',
    name: 'Claude Opus 5.5',
    id: 'opus-5-5',
    levels: ['low', 'medium', 'high', 'xhigh', 'max'],
    max: '128,000',
    provider: 'Anthropic',
    group: 'Claude',
    color: brandColor.claude,
  },
  {
    icon: '/assets/icon-claude.png',
    name: 'Claude Sonnet 5.5',
    id: 'sonnet-5-5',
    levels: ['low', 'medium', 'high', 'xhigh', 'max'],
    max: '128,000',
    provider: 'Anthropic',
    group: 'Claude',
    color: brandColor.claude,
  },
  {
    icon: '/assets/icon-claude.png',
    name: 'Claude Haiku 5.5',
    id: 'haiku-5-5',
    levels: ['low', 'medium', 'high', 'xhigh', 'max'],
    max: '128,000',
    context: '1M',
    provider: 'Anthropic',
    group: 'Claude',
    color: brandColor.claude,
  },
  {
    icon: '/assets/icon-codex.png',
    name: 'GPT 6.3 Astra',
    id: 'gpt-6.3-astra',
    levels: ['low', 'medium', 'high', 'xhigh', 'max'],
    max: '128,000',
    context: '272k',
    provider: 'OpenAI',
    group: 'ChatGPT',
    color: brandColor.chatgpt,
  },
  {
    icon: '/assets/icon-codex.png',
    name: 'GPT 6.2 Sol',
    id: 'gpt-6.2-sol',
    levels: ['low', 'medium', 'high', 'xhigh', 'max'],
    max: '128,000',
    context: '272k',
    provider: 'OpenAI',
    group: 'ChatGPT',
    color: brandColor.chatgpt,
  },
  {
    icon: '/assets/icon-codex.png',
    name: 'GPT 6.1 Terra',
    id: 'gpt-6.1-terra',
    levels: ['low', 'medium', 'high', 'xhigh', 'max'],
    max: '128,000',
    context: '272k',
    provider: 'OpenAI',
    group: 'ChatGPT',
    color: brandColor.chatgpt,
  },
  {
    icon: '/assets/icon-codex.png',
    name: 'GPT 6 Luna',
    id: 'gpt-6-luna',
    levels: ['low', 'medium', 'high', 'xhigh', 'max'],
    max: '128,000',
    context: '272k',
    provider: 'OpenAI',
    group: 'ChatGPT',
    color: brandColor.chatgpt,
  },
  {
    icon: '/assets/icon-gemini.png',
    name: 'Gemini 3.8 Flash (High)',
    id: 'gemini-3.8-flash-high',
    levels: ['high'],
    max: '65,536',
    provider: 'Google',
    group: 'Antigravity',
    color: brandColor.gemini,
  },
  {
    icon: '/assets/icon-claude.png',
    name: 'Claude Sonnet 5.5 (High)',
    id: 'ag-c55s-high',
    levels: ['high'],
    max: '128,000',
    context: '1M',
    provider: 'Google',
    group: 'Antigravity',
    color: brandColor.claude,
  },
  {
    icon: '/assets/icon-claude.png',
    name: 'Claude Opus 5.5 (High)',
    id: 'ag-c55o-high',
    levels: ['high'],
    max: '128,000',
    context: '1M',
    provider: 'Google',
    group: 'Antigravity',
    color: brandColor.claude,
  },
  {
    icon: '/assets/icon-claude.png',
    name: 'Claude Sonnet 4.6 (Thinking)',
    id: 'ag-c46s-thinking',
    levels: ['high'],
    max: '64,000',
    provider: 'Google',
    group: 'Antigravity',
    color: brandColor.claude,
  },
  {
    icon: '/assets/icon-claude.png',
    name: 'Claude Opus 4.6 (Thinking)',
    id: 'ag-c46o-thinking',
    levels: ['high'],
    max: '64,000',
    provider: 'Google',
    group: 'Antigravity',
    color: brandColor.claude,
  },
  {
    icon: '/assets/icon-grok.svg',
    name: 'Grok 4.7',
    id: 'grok-4.7',
    levels: ['low', 'medium', 'high', 'xhigh'],
    max: '128,000',
    context: '500k',
    provider: 'xAI',
    group: 'Grok',
    color: brandColor.grok,
  },
  {
    icon: '/assets/icon-grok.svg',
    name: 'Grok 4.7 Fast',
    id: 'grok-4.7-build-fast',
    levels: ['low', 'medium', 'high', 'xhigh'],
    max: '128,000',
    context: '500k',
    provider: 'xAI',
    group: 'Grok',
    color: brandColor.grok,
  },
]
