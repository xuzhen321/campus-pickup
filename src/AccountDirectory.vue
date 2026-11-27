<script setup>
import { computed, onMounted, ref } from 'vue'
import { request } from './pickup'

const filters = ref({ query: '', role: '' })
const data = ref(null)
const busy = ref(false)
const error = ref('')
const notice = ref('')
const draft = ref({ username: '', password: '', role: 'user' })
const reset = ref({ id: 0, username: '', password: '' })
const pages = computed(() => data.value?.pages ?? 1)
const roleLabels = { admin: '管理员', user: '普通用户' }

async function run(action) {
  if (busy.value) return
  busy.value = true
  error.value = ''
  notice.value = ''
  try { await action() }
  catch (failure) { error.value = failure.message }
  finally { busy.value = false }
}

async function load(page = 1, criteria = filters.value) {
  data.value = await request('/api/admin/accounts?' + new URLSearchParams({
    query: criteria.query, role: criteria.role, page,
  }))
}

function listPage(page = 1) {
  return run(() => load(page))
}

function clearFilters() {
  filters.value = { query: '', role: '' }
  return listPage(1)
}

function createAccount() {
  return run(async () => {
    const created = await request('/api/admin/accounts', { ...draft.value })
    notice.value = '账号「' + created.username + '」已创建，角色：' + roleLabels[created.role] + '。'
    draft.value = { username: '', password: '', role: 'user' }
    await load(1)
  })
}

function startReset(account) {
  reset.value = { id: account.id, username: account.username, password: '' }
  notice.value = ''
  error.value = ''
}

function saveReset() {
  return run(async () => {
    await request('/api/admin/accounts/' + reset.value.id + '/password', { new_password: reset.value.password })
    notice.value = '已重置「' + reset.value.username + '」的密码，该账号需用新密码重新登录。'
    reset.value = { id: 0, username: '', password: '' }
    await load(data.value?.page ?? 1)
  })
}

function remove(account) {
  if (!window.confirm('确认删除账号 ' + account.username + '？该操作不可撤销。')) return
  return run(async () => {
    await request('/api/admin/accounts/' + account.id, undefined, undefined, 'DELETE')
    notice.value = '账号「' + account.username + '」已删除。'
    await load(data.value?.page ?? 1)
  })
}

onMounted(() => listPage(1))
</script>

<template>
  <main class="shell admin-shell">
    <section class="page-heading">
      <div>
        <h1>人员管理</h1>
        <p v-if="data" class="muted">
          共 {{ data.summary.total }} 个账号（管理员 {{ data.summary.admins }} · 普通用户 {{ data.summary.users }}）
        </p>
      </div>
      <button type="button" class="button secondary" :disabled="busy" @click="listPage(data?.page ?? 1)">刷新</button>
    </section>
    <p v-if="error" class="notice warning" role="alert">{{ error }}</p>
    <p v-if="notice" class="notice" role="status">{{ notice }}</p>

    <section class="panel">
      <h2>新建账号</h2>
      <form class="admin-form filters" @submit.prevent="createAccount">
        <label>用户名<input v-model.trim="draft.username" maxlength="32" placeholder="字母、数字、下划线等" required></label>
        <label>初始密码<input v-model="draft.password" type="password" minlength="8" maxlength="128" placeholder="至少 8 位" autocomplete="new-password" required></label>
        <label>角色<select v-model="draft.role">
          <option value="user">普通用户</option>
          <option value="admin">管理员</option>
        </select></label>
        <button class="button primary" :disabled="busy">新建账号</button>
      </form>
      <p class="muted compact">新建后把用户名和初始密码交给本人，登录后可在 App 或网页里自行修改密码。</p>
    </section>

    <section class="panel">
      <h2>全部账号</h2>
      <form class="admin-form filters" @submit.prevent="listPage(1)">
        <label>用户名<input v-model.trim="filters.query" maxlength="32" placeholder="按用户名搜索"></label>
        <label>角色<select v-model="filters.role">
          <option value="">全部角色</option>
          <option value="admin">管理员</option>
          <option value="user">普通用户</option>
        </select></label>
        <button class="button primary" :disabled="busy">查询</button>
        <button type="button" class="button secondary" :disabled="busy" @click="clearFilters">清空</button>
      </form>

      <div v-if="data?.items.length" class="table-wrap" tabindex="0" aria-label="账号列表">
        <table>
          <thead>
            <tr><th>账号</th><th>角色</th><th>有效会话</th><th>待取件</th><th>已取件</th><th>已删除</th><th>包裹合计</th><th>操作</th></tr>
          </thead>
          <tbody>
            <tr v-for="account in data.items" :key="account.id">
              <td>{{ account.username }}</td>
              <td><span class="tag" :class="{ here: account.role === 'admin' }">{{ roleLabels[account.role] }}</span></td>
              <td><span v-if="account.sessions">{{ account.sessions }}</span><span v-else class="muted">—</span></td>
              <td>{{ account.pending }}</td>
              <td>{{ account.picked_up }}</td>
              <td>{{ account.discarded }}</td>
              <td>{{ account.total }}</td>
              <td class="inline-actions">
                <button type="button" class="button secondary small" :disabled="busy" @click="startReset(account)">重置密码</button>
                <button type="button" class="button danger small" :disabled="busy" @click="remove(account)">删除</button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <p v-else-if="data" class="notice">没有符合条件的账号。</p>

      <form v-if="reset.id" class="admin-form filters reset-form" @submit.prevent="saveReset">
        <label>为「{{ reset.username }}」设置新密码
          <input v-model="reset.password" type="password" minlength="8" maxlength="128" placeholder="至少 8 位" autocomplete="new-password" required>
        </label>
        <button class="button primary" :disabled="busy">保存</button>
        <button type="button" class="button secondary" :disabled="busy" @click="reset = { id: 0, username: '', password: '' }">取消</button>
      </form>

      <nav v-if="pages > 1" class="pagination" aria-label="分页">
        <span>第 {{ data.page }} / {{ pages }} 页 · 共 {{ data.total }} 个账号</span>
        <button class="button secondary small" type="button" :disabled="busy || data.page <= 1" @click="listPage(data.page - 1)">上一页</button>
        <button class="button secondary small" type="button" :disabled="busy || data.page >= pages" @click="listPage(data.page + 1)">下一页</button>
      </nav>
    </section>
  </main>
</template>
