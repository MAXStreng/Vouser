import AISettings from './AISettings'
import { useCallback, useEffect, useMemo, useState } from 'react'
import {
  Crown,
  Sparkles,
  KeyRound,
  LogOut,
  RefreshCw,
  Search,
  ShieldAlert,
  Smartphone,
  Trash2,
  UserPen,
  Users,
  X,
} from 'lucide-react'
import {
  GlassActionButton,
  GlassBadge,
  GlassButton,
  GlassButtonGroup,
  GlassButtonGroupItem,
  GlassButtonGroupSeparator,
  GlassCard,
  GlassCounter,
  GlassSlideToConfirm,
  GlassTabs,
} from '@/components/liquid-glass'

type DeviceInfo = {
  device_id: string
  device_name: string
  device_model: string
  os_version: string
  created_at: string
  last_active_at: string
}

type AdminUser = {
  uid: string
  provider: string
  account_identifier: string
  username: string
  bio: string
  is_member: boolean
  membership_plan: string
  is_lifetime: boolean
  membership_expires_at: string | null
  trial_used: boolean
  last_username_change_month: string | null
  created_at: string
  updated_at: string
  devices: DeviceInfo[]
}

type VersionPolicy = {
  min_build: number
  min_version: string
  update_message: string
  update_url: string
}

type OverviewData = {
  stats: {
    total_users: number
    active_members: number
    lifetime_members: number
    online_sessions: number
  }
  version_policy: VersionPolicy
  users: AdminUser[]
}

type FilterMode = 'all' | 'members' | 'free'
type ActiveModal =
  | null
  | { kind: 'membership'; uid: string }
  | { kind: 'devices'; uid: string }
  | { kind: 'profile'; uid: string }
  | { kind: 'delete'; uid: string }
  | { kind: 'version' }

const TOKEN_KEY = 'vouser_admin_token_v1'

function fmtTime(iso?: string | null): string {
  if (!iso) return '—'
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return iso
  return d.toLocaleString('zh-CN', { hour12: false })
}

function planBadge(u: AdminUser): { text: string; tone: 'life' | 'pro' | 'free' } {
  if (!u.is_member) return { text: '免费版', tone: 'free' }
  if (u.is_lifetime || u.membership_plan === 'lifetime') {
    return { text: '终身会员', tone: 'life' }
  }
  const names: Record<string, string> = { trial: '试用', monthly: '月度', yearly: '年度' }
  const label = names[u.membership_plan] || 'Pro'
  if (u.membership_expires_at) {
    const diff = new Date(u.membership_expires_at).getTime() - Date.now()
    if (diff > 0) {
      const days = Math.ceil(diff / 86_400_000)
      return { text: `${label} · 剩 ${days} 天`, tone: 'pro' }
    }
  }
  return { text: label, tone: 'pro' }
}

export default function App() {
  const [showAI, setShowAI] = useState(false)
  const [token, setToken] = useState<string>(() => sessionStorage.getItem(TOKEN_KEY) || '')
  useEffect(() => { if (!token) setShowAI(false) }, [token])
  const [password, setPassword] = useState('')
  const [overview, setOverview] = useState<OverviewData | null>(null)
  const [filter, setFilter] = useState<FilterMode>('all')
  const [search, setSearch] = useState('')
  const [loading, setLoading] = useState(false)
  const [modal, setModal] = useState<ActiveModal>(null)
  const [toast, setToast] = useState<{ msg: string; err: boolean } | null>(null)

  // Modal form states
  const [customDays, setCustomDays] = useState('30')
  const [stackDays, setStackDays] = useState(true)
  const [resetTrial, setResetTrial] = useState(false)

  const [editUsername, setEditUsername] = useState('')
  const [editBio, setEditBio] = useState('')
  const [resetMonth, setResetMonth] = useState(false)

  const [vMinBuild, setVMinBuild] = useState('46')
  const [vMinVer, setVMinVer] = useState('1.0.0')
  const [vMsg, setVMsg] = useState('')
  const [vUrl, setVUrl] = useState('')

  const notify = useCallback((msg: string, err = false) => {
    setToast({ msg, err })
  }, [])

  useEffect(() => {
    if (!toast) return
    const id = window.setTimeout(() => setToast(null), 2800)
    return () => window.clearTimeout(id)
  }, [toast])

  const api = useCallback(
    async (method: 'GET' | 'POST', path: string, body?: Record<string, unknown>) => {
      const headers: Record<string, string> = { Accept: 'application/json' }
      if (token) headers['X-Admin-Token'] = token
      if (body !== undefined) headers['Content-Type'] = 'application/json'
      const mount = window.location.pathname.startsWith('/vouser-admin/') ? '/vouser-admin' : ''
      const res = await fetch(mount + path, {
        method,
        headers,
        body: body !== undefined ? JSON.stringify(body) : undefined,
      })
      const json = await res.json().catch(() => ({}))
      if (res.status === 401 && path !== '/api/v1/admin/login') {
        sessionStorage.removeItem(TOKEN_KEY)
        setToken('')
        throw new Error(json.message || '管理员登录已过期，请重新登录')
      }
      if (!res.ok) {
        throw new Error(json.message || `请求失败 (${res.status})`)
      }
      return json
    },
    [token]
  )

  const loadOverview = useCallback(
    async (qStr = search, mode = filter) => {
      if (!token) return
      setLoading(true)
      try {
        const data = (await api(
          'GET',
          `/api/v1/admin/overview?q=${encodeURIComponent(qStr.trim())}&filter=${mode}`
        )) as OverviewData
        setOverview(data)
      } catch (e: unknown) {
        notify(e instanceof Error ? e.message : '加载失败', true)
      } finally {
        setLoading(false)
      }
    },
    [api, filter, notify, search, token]
  )

  useEffect(() => {
    if (!token || showAI) return
    const t = window.setTimeout(() => {
      void loadOverview(search, filter)
    }, 180)
    return () => window.clearTimeout(t)
  }, [token, search, filter, loadOverview, showAI])

  const modalUser = useMemo(() => {
    if (!modal || modal.kind === 'version') return null
    return overview?.users.find((u) => u.uid === modal.uid) || null
  }, [modal, overview])

  const handleLogin = async () => {
    const clean = password.trim()
    if (!clean) {
      notify('请输入管理员密码', true)
      throw new Error('empty password')
    }
    const res = await api('POST', '/api/v1/admin/login', { password: clean })
    sessionStorage.setItem(TOKEN_KEY, res.token)
    setToken(res.token)
    setPassword('')
    notify('已进入 Vouser 管理后台')
  }

  const handleLogout = async () => {
    try {
      await api('POST', '/api/v1/admin/logout', {})
    } catch {
      // ignore
    }
    sessionStorage.removeItem(TOKEN_KEY)
    setToken('')
    setOverview(null)
    setModal(null)
  }

  const openProfile = (u: AdminUser) => {
    setEditUsername(u.username)
    setEditBio(u.bio || '')
    setResetMonth(false)
    setModal({ kind: 'profile', uid: u.uid })
  }

  const openMembership = (u: AdminUser) => {
    setCustomDays('30')
    setStackDays(true)
    setResetTrial(false)
    setModal({ kind: 'membership', uid: u.uid })
  }

  const openVersion = () => {
    const p = overview?.version_policy
    setVMinBuild(String(p?.min_build ?? 46))
    setVMinVer(p?.min_version || '1.0.0')
    setVMsg(p?.update_message || '')
    setVUrl(p?.update_url || '')
    setModal({ kind: 'version' })
  }

  const applyMembership = async (uid: string, action: string) => {
    try {
      const days = Math.max(1, parseInt(customDays || '30', 10) || 30)
      await api('POST', '/api/v1/admin/user/membership', {
        uid,
        action,
        days,
        stack: stackDays,
        reset_trial: resetTrial,
      })
      setModal(null)
      notify('会员状态已更新')
      await loadOverview()
    } catch (e: unknown) {
      notify(e instanceof Error ? e.message : '操作失败', true)
    }
  }

  const kickDevice = async (uid: string, device_id: string, kick_all: boolean) => {
    await api('POST', '/api/v1/admin/user/kick', { uid, device_id, kick_all })
    setModal(null)
    notify(kick_all ? '已踢出该用户全部设备' : '目标设备已下线')
    await loadOverview()
  }

  const saveProfile = async (uid: string) => {
    await api('POST', '/api/v1/admin/user/profile', {
      uid,
      username: editUsername.trim(),
      bio: editBio.trim(),
      reset_username_month: resetMonth,
    })
    setModal(null)
    notify('用户资料已保存')
    await loadOverview()
  }

  const deleteUser = async (uid: string) => {
    await api('POST', '/api/v1/admin/user/delete', { uid })
    setModal(null)
    notify('用户已永久删除')
    await loadOverview()
  }

  const saveVersionPolicy = async () => {
    await api('POST', '/api/v1/admin/settings/version', {
      min_build: parseInt(vMinBuild || '0', 10) || 0,
      min_version: vMinVer.trim() || '1.0.0',
      update_message: vMsg.trim(),
      update_url: vUrl.trim(),
    })
    setModal(null)
    notify('版本门禁已实时更新')
    await loadOverview()
  }

  return (
    <div className="relative min-h-screen w-full overflow-x-hidden">
      <div className="vouser-backdrop" />

      <div className="relative z-10">
        {!token ? (
          <main className="flex min-h-screen items-center justify-center px-4 py-10">
            <GlassCard className="w-full max-w-md rounded-[30px] p-7">
              <div className="mb-6 flex items-center justify-between">
                <div className="flex items-center gap-3.5">
                  <div className="grid size-11 place-items-center rounded-2xl bg-gradient-to-br from-[#fa7252] to-[#e33d7a] text-xl font-black text-white shadow-md">
                    V
                  </div>
                  <div>
                    <h1 className="text-xl font-extrabold tracking-tight">Vouser 管理后台</h1>
                    <p className="text-xs opacity-65">Liquid Glass Console</p>
                  </div>
                </div>
                <GlassBadge dotColor="#6366f1">Admin</GlassBadge>
              </div>

              <div className="space-y-4">
                <div>
                  <label className="mb-1.5 block text-xs font-semibold opacity-70" htmlFor="admin-pwd">
                    管理员密码
                  </label>
                  <div className="relative">
                    <KeyRound className="pointer-events-none absolute top-1/2 left-3.5 size-4 -translate-y-1/2 opacity-50" />
                    <input
                      id="admin-pwd"
                      type="password"
                      value={password}
                      onChange={(e) => setPassword(e.target.value)}
                      onKeyDown={(e) => {
                        if (e.key === 'Enter') {
                          void handleLogin().catch((err) => {
                            if (err instanceof Error && err.message !== 'empty password') {
                              notify(err.message, true)
                            }
                          })
                        }
                      }}
                      placeholder="输入 VOUSER_ADMIN_PASSWORD"
                      autoComplete="current-password"
                      className="w-full rounded-2xl border border-indigo-500/20 bg-white/65 py-3 pr-4 pl-10 text-sm outline-none transition focus:border-indigo-500 dark:bg-slate-900/55"
                    />
                  </div>
                </div>

                <div className="pt-1">
                  <GlassActionButton
                    material="tinted"
                    size="lg"
                    sweep
                    className="w-full bg-indigo-600 text-white"
                    pendingLabel="验证中…"
                    successLabel="登录成功"
                    errorLabel="密码错误"
                    onAction={handleLogin}
                    onActionError={(err) => {
                      if (err instanceof Error && err.message !== 'empty password') {
                        notify(err.message, true)
                      }
                    }}
                  >
                    登录后台
                  </GlassActionButton>
                </div>
              </div>
            </GlassCard>
          </main>
        ) : (
          <main className="mx-auto max-w-6xl space-y-5 px-4 py-6 sm:px-6">
            {/* Top Bar */}
            <header className="flex flex-wrap items-center justify-between gap-4">
              <div className="flex items-center gap-3.5">
                <div className="grid size-11 place-items-center rounded-2xl bg-gradient-to-br from-[#fa7252] to-[#e33d7a] text-xl font-black text-white shadow-md">
                  V
                </div>
                <div>
                  <div className="flex items-center gap-2.5">
                    <h1 className="text-xl font-extrabold tracking-tight">Vouser 管理后台</h1>
                    <GlassBadge dotColor="#22c55e">Online</GlassBadge>
                  </div>
                </div>
              </div>

              <GlassButtonGroup aria-label="后台导航操作" material="clear">
                <GlassButtonGroupItem onClick={openVersion}>
                  <ShieldAlert className="mr-1.5 inline size-4" />
                  版本门禁
                </GlassButtonGroupItem>
                <GlassButtonGroupSeparator />
                <GlassButtonGroupItem onClick={() => void loadOverview()}>
                  <RefreshCw className={`mr-1.5 inline size-4 ${loading ? 'animate-spin' : ''}`} />
                  刷新
                </GlassButtonGroupItem>
                <GlassButtonGroupSeparator />
                <GlassButtonGroupItem onClick={() => void handleLogout()}>
                  <LogOut className="mr-1.5 inline size-4 text-rose-500" />
                  退出
                </GlassButtonGroupItem>
              </GlassButtonGroup>
            </header>

            {showAI ? (
              <AISettings api={api} notify={notify} back={() => setShowAI(false)} />
            ) : (<>
            <GlassButton onClick={() => setShowAI(true)}>
              <Sparkles className="mr-2 inline size-4 text-indigo-500" />Vouser AI 配置
            </GlassButton>
            {/* 4 KPI Stat Cards with rolling GlassCounter */}
            <section className="grid grid-cols-2 gap-3.5 lg:grid-cols-4">
              <GlassCard className="rounded-[24px] p-5">
                <div className="flex items-center justify-between text-xs font-semibold opacity-65">
                  <span>总注册用户</span>
                  <Users className="size-4 text-indigo-500" />
                </div>
                <div className="mt-2.5 text-3xl font-extrabold tracking-tight">
                  <GlassCounter value={overview?.stats.total_users ?? 0} />
                </div>
              </GlassCard>

              <GlassCard className="rounded-[24px] p-5">
                <div className="flex items-center justify-between text-xs font-semibold opacity-65">
                  <span>有效会员</span>
                  <Crown className="size-4 text-amber-500" />
                </div>
                <div className="mt-2.5 flex items-baseline gap-2">
                  <span className="text-3xl font-extrabold tracking-tight text-amber-500">
                    <GlassCounter value={overview?.stats.active_members ?? 0} />
                  </span>
                  <span className="text-xs opacity-65">
                    终身 {overview?.stats.lifetime_members ?? 0}
                  </span>
                </div>
              </GlassCard>

              <GlassCard className="rounded-[24px] p-5">
                <div className="flex items-center justify-between text-xs font-semibold opacity-65">
                  <span>在线设备</span>
                  <Smartphone className="size-4 text-emerald-500" />
                </div>
                <div className="mt-2.5 text-3xl font-extrabold tracking-tight text-emerald-500">
                  <GlassCounter value={overview?.stats.online_sessions ?? 0} />
                </div>
              </GlassCard>

              <GlassCard className="rounded-[24px] p-5">
                <div className="flex items-center justify-between text-xs font-semibold opacity-65">
                  <span>最低允许版本</span>
                  <ShieldAlert className="size-4 text-indigo-500" />
                </div>
                <div className="mt-2.5 flex items-baseline gap-2">
                  <span className="text-3xl font-extrabold tracking-tight text-indigo-500">
                    <GlassCounter value={overview?.version_policy.min_build ?? 0} />
                  </span>
                  <span className="text-xs opacity-65">
                    v{overview?.version_policy.min_version ?? '1.0.0'}
                  </span>
                </div>
              </GlassCard>
            </section>

            {/* Filter & Search Bar with GlassTabs */}
            <GlassCard className="rounded-[24px] p-4">
              <div className="flex flex-wrap items-center justify-between gap-3">
                <div className="relative min-w-[220px] flex-1 max-w-md">
                  <Search className="pointer-events-none absolute top-1/2 left-3.5 size-4 -translate-y-1/2 opacity-50" />
                  <input
                    type="search"
                    value={search}
                    onChange={(e) => setSearch(e.target.value)}
                    placeholder="搜索 UID / 用户名 / 邮箱…"
                    className="w-full rounded-full border border-indigo-500/20 bg-white/60 py-2.5 pr-4 pl-10 text-sm outline-none transition focus:border-indigo-500 dark:bg-slate-900/50"
                  />
                </div>

                <GlassTabs<FilterMode>
                  aria-label="筛选用户类型"
                  size="sm"
                  value={filter}
                  onValueChange={setFilter}
                  options={[
                    { value: 'all', label: '全部用户' },
                    { value: 'members', label: '仅会员' },
                    { value: 'free', label: '免费版' },
                  ]}
                />
              </div>
            </GlassCard>

            {/* User List Table */}
            <GlassCard className="overflow-hidden rounded-[26px] p-0">
              <div className="overflow-x-auto">
                <table className="w-full min-w-[860px] border-collapse text-left text-sm">
                  <thead>
                    <tr className="border-b border-indigo-500/15 bg-indigo-500/[0.05] text-xs font-bold opacity-70">
                      <th className="px-4 py-3.5">UID</th>
                      <th className="px-4 py-3.5">用户名</th>
                      <th className="px-4 py-3.5">登录账号</th>
                      <th className="px-4 py-3.5">会员状态</th>
                      <th className="px-4 py-3.5">在线设备</th>
                      <th className="px-4 py-3.5">注册时间</th>
                      <th className="px-4 py-3.5 text-right">操作</th>
                    </tr>
                  </thead>
                  <tbody>
                    {!overview?.users.length ? (
                      <tr>
                        <td colSpan={7} className="px-4 py-12 text-center text-sm opacity-60">
                          {loading ? '正在加载用户数据…' : '暂无匹配的用户记录'}
                        </td>
                      </tr>
                    ) : (
                      overview.users.map((u) => {
                        const badge = planBadge(u)
                        const devCount = u.devices.length
                        return (
                          <tr
                            key={u.uid}
                            className="border-b border-indigo-500/10 transition hover:bg-indigo-500/[0.04] last:border-b-0"
                          >
                            <td className="px-4 py-3.5 font-mono font-bold tabular-nums">{u.uid}</td>
                            <td className="px-4 py-3.5">
                              <div className="font-semibold">{u.username}</div>
                              {u.bio && (
                                <div className="max-w-[180px] truncate text-xs opacity-60">{u.bio}</div>
                              )}
                            </td>
                            <td className="px-4 py-3.5">
                              <div className="text-xs font-medium">{u.account_identifier || '—'}</div>
                              <div className="text-[11px] opacity-55">
                                {u.provider === 'apple' ? 'Apple ID' : '邮箱账号'}
                              </div>
                            </td>
                            <td className="px-4 py-3.5">
                              <span
                                className={`inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-bold ${
                                  badge.tone === 'life'
                                    ? 'bg-indigo-500/15 text-indigo-600 dark:text-indigo-300'
                                    : badge.tone === 'pro'
                                      ? 'bg-amber-500/15 text-amber-600 dark:text-amber-300'
                                      : 'bg-slate-500/12 opacity-70'
                                }`}
                              >
                                {badge.text}
                              </span>
                              {u.membership_expires_at && (
                                <div className="mt-1 text-[11px] opacity-55">
                                  至 {fmtTime(u.membership_expires_at)}
                                </div>
                              )}
                            </td>
                            <td className="px-4 py-3.5">
                              <span
                                className={`inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-bold tabular-nums ${
                                  devCount > 0
                                    ? 'bg-emerald-500/15 text-emerald-600 dark:text-emerald-300'
                                    : 'bg-slate-500/12 opacity-60'
                                }`}
                              >
                                {devCount} / 3
                              </span>
                            </td>
                            <td className="whitespace-nowrap px-4 py-3.5 text-xs opacity-65 tabular-nums">
                              {fmtTime(u.created_at)}
                            </td>
                            <td className="px-4 py-3.5 text-right">
                              <div className="inline-flex justify-end">
                                <GlassButtonGroup aria-label={`管理 ${u.username}`} size="sm" material="clear">
                                  <GlassButtonGroupItem onClick={() => openMembership(u)}>
                                    <Crown className="mr-1 inline size-3.5 text-amber-500" />
                                    会员
                                  </GlassButtonGroupItem>
                                  <GlassButtonGroupSeparator />
                                  <GlassButtonGroupItem onClick={() => setModal({ kind: 'devices', uid: u.uid })}>
                                    <Smartphone className="mr-1 inline size-3.5 text-indigo-500" />
                                    设备
                                  </GlassButtonGroupItem>
                                  <GlassButtonGroupSeparator />
                                  <GlassButtonGroupItem onClick={() => openProfile(u)}>
                                    <UserPen className="mr-1 inline size-3.5" />
                                    资料
                                  </GlassButtonGroupItem>
                                  <GlassButtonGroupSeparator />
                                  <GlassButtonGroupItem onClick={() => setModal({ kind: 'delete', uid: u.uid })}>
                                    <Trash2 className="size-3.5 text-rose-500" />
                                  </GlassButtonGroupItem>
                                </GlassButtonGroup>
                              </div>
                            </td>
                          </tr>
                        )
                      })
                    )}
                  </tbody>
                </table>
              </div>
            </GlassCard>
            </>)}
          </main>
        )}
      </div>

      {/* Modals */}
      {modal && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-950/45 p-4 backdrop-blur-sm"
          onClick={(e) => {
            if (e.target === e.currentTarget) setModal(null)
          }}
        >
          {modal.kind === 'membership' && modalUser && (
            <GlassCard className="w-full max-w-md space-y-4 rounded-[28px] p-6">
              <div className="flex items-center justify-between">
                <div>
                  <h2 className="text-lg font-extrabold">管理会员</h2>
                  <p className="text-xs opacity-65">
                    {modalUser.username} · UID {modalUser.uid}
                  </p>
                </div>
                <GlassButton size="sm" onClick={() => setModal(null)} aria-label="关闭">
                  <X className="size-4" />
                </GlassButton>
              </div>

              <div className="grid grid-cols-2 gap-2.5">
                <GlassButton
                  material="tinted"
                  className="bg-amber-500 text-white"
                  onClick={() => void applyMembership(modalUser.uid, 'monthly')}
                >
                  + 一个月 (30天)
                </GlassButton>
                <GlassButton
                  material="tinted"
                  className="bg-amber-600 text-white"
                  onClick={() => void applyMembership(modalUser.uid, 'yearly')}
                >
                  + 一年 (365天)
                </GlassButton>
                <GlassButton
                  material="tinted"
                  className="bg-indigo-600 text-white"
                  onClick={() => void applyMembership(modalUser.uid, 'lifetime')}
                >
                  设为终身会员
                </GlassButton>
                <GlassButton
                  material="tinted"
                  className="bg-rose-500 text-white"
                  onClick={() => void applyMembership(modalUser.uid, 'free')}
                >
                  撤销会员
                </GlassButton>
              </div>

              <div className="flex items-center gap-2.5 pt-1">
                <input
                  type="number"
                  min={1}
                  max={3650}
                  value={customDays}
                  onChange={(e) => setCustomDays(e.target.value)}
                  className="w-full rounded-2xl border border-indigo-500/20 bg-white/65 px-3.5 py-2.5 text-sm outline-none focus:border-indigo-500 dark:bg-slate-900/55"
                  placeholder="自定义天数"
                />
                <GlassButton
                  size="md"
                  className="shrink-0"
                  onClick={() => void applyMembership(modalUser.uid, 'custom_days')}
                >
                  应用天数
                </GlassButton>
              </div>

              <div className="space-y-2 text-xs">
                <label className="flex cursor-pointer items-center gap-2">
                  <input
                    type="checkbox"
                    checked={stackDays}
                    onChange={(e) => setStackDays(e.target.checked)}
                    className="size-4 accent-indigo-600"
                  />
                  在已有未到期时长上叠加
                </label>
                <label className="flex cursor-pointer items-center gap-2">
                  <input
                    type="checkbox"
                    checked={resetTrial}
                    onChange={(e) => setResetTrial(e.target.checked)}
                    className="size-4 accent-indigo-600"
                  />
                  同时重置 3 天免费试用资格
                </label>
              </div>
            </GlassCard>
          )}

          {modal.kind === 'devices' && modalUser && (
            <GlassCard className="w-full max-w-md space-y-4 rounded-[28px] p-6">
              <div className="flex items-center justify-between">
                <div>
                  <h2 className="text-lg font-extrabold">在线设备（{modalUser.devices.length}/3）</h2>
                  <p className="text-xs opacity-65">
                    {modalUser.username} · UID {modalUser.uid}
                  </p>
                </div>
                <GlassButton size="sm" onClick={() => setModal(null)} aria-label="关闭">
                  <X className="size-4" />
                </GlassButton>
              </div>

              {modalUser.devices.length === 0 ? (
                <div className="py-6 text-center text-sm opacity-60">暂无在线设备</div>
              ) : (
                <>
                  <div className="max-h-64 space-y-2.5 overflow-y-auto pr-1">
                    {modalUser.devices.map((d) => (
                      <div
                        key={d.device_id}
                        className="flex items-center justify-between gap-3 rounded-2xl border border-indigo-500/15 bg-white/50 px-3.5 py-2.5 dark:bg-slate-900/45"
                      >
                        <div className="min-w-0">
                          <div className="truncate text-sm font-bold">{d.device_name}</div>
                          <div className="text-xs opacity-65">
                            {d.device_model} · {d.os_version}
                          </div>
                          <div className="text-[11px] opacity-55">活跃 {fmtTime(d.last_active_at)}</div>
                        </div>
                        <GlassButton
                          size="sm"
                          material="tinted"
                          className="shrink-0 bg-rose-500 text-white"
                          onClick={() => void kickDevice(modalUser.uid, d.device_id, false)}
                        >
                          踢出
                        </GlassButton>
                      </div>
                    ))}
                  </div>

                  <div className="pt-1">
                    <GlassSlideToConfirm
                      size="md"
                      fillClassName="bg-rose-500/25"
                      pendingLabel="正在下线…"
                      successLabel="已踢出全部"
                      onConfirm={() => kickDevice(modalUser.uid, '', true)}
                      onConfirmError={(e) => notify(e instanceof Error ? e.message : '操作失败', true)}
                    >
                      滑动踢出全部设备
                    </GlassSlideToConfirm>
                  </div>
                </>
              )}
            </GlassCard>
          )}

          {modal.kind === 'profile' && modalUser && (
            <GlassCard className="w-full max-w-md space-y-4 rounded-[28px] p-6">
              <div className="flex items-center justify-between">
                <div>
                  <h2 className="text-lg font-extrabold">编辑资料</h2>
                  <p className="text-xs opacity-65">UID {modalUser.uid}</p>
                </div>
                <GlassButton size="sm" onClick={() => setModal(null)} aria-label="关闭">
                  <X className="size-4" />
                </GlassButton>
              </div>

              <div className="space-y-3">
                <div>
                  <label className="mb-1 block text-xs font-semibold opacity-70">用户名（最多 8 字）</label>
                  <input
                    value={editUsername}
                    onChange={(e) => setEditUsername(e.target.value)}
                    maxLength={8}
                    className="w-full rounded-2xl border border-indigo-500/20 bg-white/65 px-3.5 py-2.5 text-sm outline-none focus:border-indigo-500 dark:bg-slate-900/55"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-semibold opacity-70">个人简介</label>
                  <textarea
                    rows={3}
                    value={editBio}
                    onChange={(e) => setEditBio(e.target.value)}
                    maxLength={160}
                    className="w-full rounded-2xl border border-indigo-500/20 bg-white/65 px-3.5 py-2.5 text-sm outline-none focus:border-indigo-500 dark:bg-slate-900/55"
                  />
                </div>
                <label className="flex cursor-pointer items-center gap-2 text-xs">
                  <input
                    type="checkbox"
                    checked={resetMonth}
                    onChange={(e) => setResetMonth(e.target.checked)}
                    className="size-4 accent-indigo-600"
                  />
                  重置本月改名次数限制
                </label>
              </div>

              <div className="flex justify-end gap-2 pt-1">
                <GlassButton size="md" onClick={() => setModal(null)}>
                  取消
                </GlassButton>
                <GlassActionButton
                  material="tinted"
                  size="md"
                  className="bg-indigo-600 text-white"
                  pendingLabel="保存中…"
                  successLabel="已保存"
                  onAction={() => saveProfile(modalUser.uid)}
                  onActionError={(e) => notify(e instanceof Error ? e.message : '保存失败', true)}
                >
                  保存修改
                </GlassActionButton>
              </div>
            </GlassCard>
          )}

          {modal.kind === 'delete' && modalUser && (
            <GlassCard className="w-full max-w-md space-y-4 rounded-[28px] p-6">
              <div className="flex items-center justify-between">
                <h2 className="text-lg font-extrabold text-rose-500">永久删除用户</h2>
                <GlassButton size="sm" onClick={() => setModal(null)} aria-label="关闭">
                  <X className="size-4" />
                </GlassButton>
              </div>
              <p className="text-sm leading-relaxed opacity-85">
                将删除 <strong>{modalUser.username}</strong>（UID <span className="font-mono">{modalUser.uid}</span>，
                {modalUser.account_identifier || 'Apple ID'}）及其所有在线会话，操作不可恢复。
              </p>
              <GlassSlideToConfirm
                size="md"
                fillClassName="bg-rose-500/30"
                pendingLabel="删除中…"
                successLabel="已删除"
                onConfirm={() => deleteUser(modalUser.uid)}
                onConfirmError={(e) => notify(e instanceof Error ? e.message : '删除失败', true)}
              >
                滑动确认永久删除
              </GlassSlideToConfirm>
            </GlassCard>
          )}

          {modal.kind === 'version' && (
            <GlassCard className="w-full max-w-md space-y-4 rounded-[28px] p-6">
              <div className="flex items-center justify-between">
                <h2 className="text-lg font-extrabold">版本门禁设置</h2>
                <GlassButton size="sm" onClick={() => setModal(null)} aria-label="关闭">
                  <X className="size-4" />
                </GlassButton>
              </div>

              <div className="grid grid-cols-2 gap-3">
                <div>
                  <label className="mb-1 block text-xs font-semibold opacity-70">最低 Build 号</label>
                  <input
                    type="number"
                    min={0}
                    value={vMinBuild}
                    onChange={(e) => setVMinBuild(e.target.value)}
                    className="w-full rounded-2xl border border-indigo-500/20 bg-white/65 px-3.5 py-2.5 text-sm outline-none focus:border-indigo-500 dark:bg-slate-900/55"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-semibold opacity-70">最低版本号</label>
                  <input
                    value={vMinVer}
                    onChange={(e) => setVMinVer(e.target.value)}
                    className="w-full rounded-2xl border border-indigo-500/20 bg-white/65 px-3.5 py-2.5 text-sm outline-none focus:border-indigo-500 dark:bg-slate-900/55"
                  />
                </div>
              </div>

              <div>
                <label className="mb-1 block text-xs font-semibold opacity-70">停用提示文案</label>
                <textarea
                  rows={2}
                  value={vMsg}
                  onChange={(e) => setVMsg(e.target.value)}
                  className="w-full rounded-2xl border border-indigo-500/20 bg-white/65 px-3.5 py-2.5 text-sm outline-none focus:border-indigo-500 dark:bg-slate-900/55"
                />
              </div>

              <div>
                <label className="mb-1 block text-xs font-semibold opacity-70">下载链接（可选）</label>
                <input
                  value={vUrl}
                  onChange={(e) => setVUrl(e.target.value)}
                  placeholder="https://..."
                  className="w-full rounded-2xl border border-indigo-500/20 bg-white/65 px-3.5 py-2.5 text-sm outline-none focus:border-indigo-500 dark:bg-slate-900/55"
                />
              </div>

              <div className="flex justify-end gap-2 pt-1">
                <GlassButton size="md" onClick={() => setModal(null)}>
                  取消
                </GlassButton>
                <GlassActionButton
                  material="tinted"
                  size="md"
                  className="bg-indigo-600 text-white"
                  pendingLabel="更新中…"
                  successLabel="已生效"
                  onAction={saveVersionPolicy}
                  onActionError={(e) => notify(e instanceof Error ? e.message : '更新失败', true)}
                >
                  立即生效
                </GlassActionButton>
              </div>
            </GlassCard>
          )}
        </div>
      )}

      {/* Floating Toast */}
      {toast && (
        <div className="pointer-events-none fixed bottom-6 left-1/2 z-[120] -translate-x-1/2">
          <div
            className={`rounded-full px-5 py-2.5 text-sm font-semibold text-white shadow-xl backdrop-blur-md ${
              toast.err ? 'bg-rose-500/95' : 'bg-slate-900/90 dark:bg-indigo-600/95'
            }`}
          >
            {toast.msg}
          </div>
        </div>
      )}
    </div>
  )
}
