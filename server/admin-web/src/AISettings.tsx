import { useEffect, useState } from 'react'
import { ArrowLeft, Clock3, KeyRound, Sparkles } from 'lucide-react'
import { GlassCard, GlassButton } from '@/components/liquid-glass'

const topics = {
  travel: '行程、交通及攻略', stay: '住宿与美食', local: '城市生活与休闲',
  language: '旅行翻译', culture: '文化、摄影与游记', safety: '旅途健康与安全', vouser: 'Vouser 使用帮助',
}
type Config = {
  topic_enabled: boolean
  topic_mode: 'travel' | 'life' | 'custom'
  topics: string[]
  refusal: string
  review_model: string
  provider: string
  base_url: string
  model: string
  api: 'chat' | 'responses'
  enabled: boolean
  daily_limit: number
  has_key: boolean
}
type Props = {
  api: (method: 'GET' | 'POST', path: string, body?: Record<string, unknown>) => Promise<Config>
  back: () => void
  notify: (message: string, err?: boolean) => void
}

const path = '/api/v1/admin/settings/ai'
const input = 'mt-2 block w-full rounded-2xl border border-indigo-500/20 bg-white/65 px-4 py-3 text-sm font-normal outline-none focus:border-indigo-500 dark:bg-slate-900/55'

export default function AISettings({ api, back, notify }: Props) {
  const [config, setConfig] = useState<Config | null>(null)
  const [original, setOriginal] = useState('')
  const [key, setKey] = useState('')
  const [clear, setClear] = useState(false)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState('')
  useEffect(() => {
    let active = true
    if (!window.isSecureContext) {
      setError('请通过 HTTPS 打开管理后台，再配置 AI 服务。')
      return
    }
    api('GET', path).then(value => {
      if (active) { setConfig(value); setOriginal(value.base_url) }
    }).catch(e => { if (active) setError(e.message) })
    return () => { active = false }
  }, [api])

  const change = (values: Partial<Config>) => {
    setConfig(prev => prev && { ...prev, ...values })
    setError('')
  }
  const changed = config?.base_url.trim().replace(/\/+$/, '') !== original
  const needsKey = config?.enabled && (!config.has_key || changed)
  const suffix = config?.api === 'responses' ? '/responses' : '/chat/completions'
  const base = config?.base_url.trim().replace(/\/+$/, '') || ''

  async function submit(event: React.FormEvent) {
    event.preventDefault()
    if (!config || saving) return
    setSaving(true)
    setError('')
    try {
      const value = await api('POST', path, { ...config, api_key: key.trim(), clear_key: clear })
      setOriginal(value.base_url)
      setConfig(value)
      setKey('')
      setClear(false)
      notify('Vouser AI 配置已保存，下次请求生效')
    } catch (e) { setError(e instanceof Error ? e.message : '保存失败') }
    finally { setSaving(false) }
  }

  return (
    <section className="space-y-5">
      <GlassButton onClick={back} disabled={saving}><ArrowLeft className="mr-2 inline size-4" />用户管理</GlassButton>
      <div className="flex items-center gap-3">
        <div className="grid size-12 place-items-center rounded-2xl bg-gradient-to-br from-indigo-500 to-violet-500 text-white"><Sparkles /></div>
        <div><h2 className="text-xl font-extrabold">Vouser AI</h2>
          <p className="text-xs opacity-70">会员专属服务 · 由 Vouser 服务端转发请求</p>
        </div>
      </div>
      {!config && <p role="status">{error || '正在加载配置…'}</p>}
      {config && <form onSubmit={submit}>
        <fieldset disabled={saving} className="grid min-w-0 gap-5 lg:grid-cols-[1.6fr_1fr]">
          <div className="min-w-0 space-y-5">
          <GlassCard className="min-w-0 space-y-5 rounded-[24px] p-6">
            <h3 className="font-bold">模型服务</h3>
            <div className="grid gap-4 sm:grid-cols-2">
              <label className="text-sm font-semibold">提供商
                <input className={input} maxLength={80} placeholder="提供商名称" required={config.enabled}
                  value={config.provider} onChange={e => change({provider:e.target.value})} />
              </label>
              <label className="text-sm font-semibold">接口格式
                <select className={input} value={config.api} onChange={e => change({api:e.target.value as Config['api']})}>
                  <option value="chat">Chat Completions</option><option value="responses">Responses</option>
                </select>
              </label>
            </div>
            <label className="block text-sm font-semibold">API 地址
              <input type="url" className={input} maxLength={1024} placeholder="https://api.example.com/v1" required={config.enabled}
                value={config.base_url} onChange={e => { change({base_url:e.target.value}); setKey('') }} />
              <span className="mt-2 block break-all text-xs font-normal opacity-70">{base ? base.endsWith(suffix) ? base : base+suffix : '填写 HTTPS 基础地址或完整接口路径'}</span>
            </label>
            <label className="block text-sm font-semibold">模型 ID
              <input className={input} maxLength={200} placeholder="填写提供商的模型标识" required={config.enabled}
                value={config.model} onChange={e => change({model:e.target.value})} />
            </label>
            <label className="block text-sm font-semibold"><KeyRound className="mr-2 inline size-4" />API 密钥
              <input className={input} type="password" autoComplete="new-password" maxLength={4096} required={needsKey}
                disabled={clear} value={key} onChange={e => setKey(e.target.value)}
                placeholder={changed && config.has_key ? '地址已变化，请重新填写' : config.has_key ? '已设置，留空保留原密钥' : '输入 API Key'} />
            </label>
            {config.has_key && <label className="flex items-center gap-2 text-xs">
              <input type="checkbox" checked={clear} onChange={e => { setClear(e.target.checked); setKey(''); change({enabled:false}) }} />
              保存时清除密钥并停用服务
            </label>}
          </GlassCard>
          <GlassCard className="space-y-4 rounded-[24px] p-6">
            <label className="flex items-center justify-between gap-2 font-bold">话题限制与语义审核
              <input type="checkbox" role="switch" className="size-5 accent-indigo-600" checked={config.topic_enabled}
                onChange={e => change({ topic_enabled: e.target.checked })} />
            </label>
            {config.topic_enabled ? <>
              <label className="block text-sm font-semibold">回答范围
                <select className={input} value={config.topic_mode} onChange={e => change({topic_mode: e.target.value as Config['topic_mode']})}>
                  <option value="life">旅行与生活智能助手（默认）</option>
                  <option value="travel">严格旅行模式</option>
                  <option value="custom">自定义话题</option>
                </select>
              </label>
              <div className="grid gap-3 text-sm sm:grid-cols-2">
                {Object.entries(topics).map(([id, name]) => (
                  <label key={id} className="flex items-center gap-2">
                    <input className="accent-indigo-600" type="checkbox" disabled={config.topic_mode !== 'custom'}
                      checked={config.topic_mode === 'custom' ? config.topics.includes(id) : config.topic_mode === 'life' || id !== 'local'}
                      onChange={e => change({topics:e.target.checked ? [...config.topics, id] : config.topics.filter(t => t !== id)})} />
                    {name}
                  </label>
                ))}
              </div>
              <label className="block text-sm font-semibold">语义审核模型 ID（选填）
                <input className={input} value={config.review_model} maxLength={200} placeholder="留空使用主模型"
                  onChange={e => change({review_model:e.target.value})} />
              </label>
              <p className="text-xs leading-5 opacity-75">使用上方同一提供商、接口和密钥。审核覆盖追问、附件文字和联网请求。被拒绝、需要澄清或审核失败时不扣会员次数，提供商可能收取审核费用。</p>
              <label className="block text-sm font-semibold">超出范围时的回复
                <textarea className={input} rows={3} required maxLength={500} value={config.refusal}
                  onChange={e => change({refusal:e.target.value})} />
              </label>
            </> : <p className="text-sm text-amber-700">关闭后将跳过语义审核，无关请求也可能消耗会员次数。</p>}
          </GlassCard>
          </div>
          <div className="space-y-5 lg:sticky lg:top-6 lg:self-start">
            <GlassCard className="space-y-5 rounded-[24px] p-6">
              <label className="flex items-center justify-between gap-2 font-bold">启用会员 AI
                <input type="checkbox" role="switch" className="size-5 accent-indigo-600" disabled={clear}
                  checked={config.enabled} onChange={e => change({enabled:e.target.checked})} />
              </label>
              <label className="block text-sm font-semibold">每位会员每日额度（次）
                <input type="number" className={input} required min={1} max={1000000} step={1}
                  value={config.daily_limit || ''} onChange={e => change({daily_limit:Number(e.target.value)})} />
              </label>
              <p className="text-xs leading-6 opacity-75"><Clock3 className="mr-1 inline size-4" />北京时间 00:00 重置。多设备共用额度，每次成功回复计 1 次。调整额度会保留今天的已用次数。</p>
              <p className="text-xs leading-6 opacity-75">联网搜索需选择 Responses 并使用支持 web_search 的模型。自定义提供商不占会员额度。</p>
              {error && <p role="alert" className="text-sm text-rose-600">{error}</p>}
              <button type="submit" className="w-full rounded-2xl bg-indigo-600 py-3 text-sm font-bold text-white hover:bg-indigo-500 disabled:opacity-50">
                {saving ? '保存中…' : '保存配置'}
              </button>
            </GlassCard>
          </div>
        </fieldset>
      </form>}
    </section>
  )
}
