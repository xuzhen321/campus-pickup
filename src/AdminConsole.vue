<script setup>
import { computed, onMounted, ref } from 'vue'
import { request } from './pickup'

defineProps({ view: String })
const filters = ref({ username: '', shelf: '', suffix: '', status: '' })
const applied = ref({ ...filters.value })
const results = ref(null)
const layout = ref({ shelves: [] })
const newShelf = ref({ id: '' })
const newParcel = ref({ username: '', code: '', shelf: '', level: '', suffix: '' })
const busy = ref(false)
const error = ref('')
const notice = ref('')
const pages = computed(() => Math.max(1, Math.ceil((results.value?.total ?? 0) / (results.value?.page_size ?? 20))))
const statusLabels = { pending: '待取件', picked_up: '已取件', discarded: '已删除' }

async function run(action) {
  if (busy.value) return
  busy.value = true
  error.value = ''
  notice.value = ''
  try { await action() }
  catch (failure) { error.value = failure.message }
  finally { busy.value = false }
}

async function getShelves() {
  layout.value = await request('/api/admin/shelves')
  if (!newParcel.value.shelf && layout.value.shelves.length) {
    newParcel.value.shelf = layout.value.shelves[0].id
  }
}

async function listPage(page = 1, criteria = applied.value) {
  results.value = await request('/api/admin/parcels?' + new URLSearchParams({ ...criteria, page }))
  applied.value = criteria
}

function refresh() {
  return run(() => Promise.all([getShelves(), listPage(results.value?.page)]))
}

function clearFilters() {
  filters.value = { username: '', shelf: '', suffix: '', status: '' }
  return run(() => listPage(1, { ...filters.value }))
}

function addParcel() {
  return run(async () => {
    const created = await request('/api/admin/parcels', { ...newParcel.value })
    newParcel.value = { username: '', code: '', shelf: newParcel.value.shelf, level: '', suffix: '' }
    notice.value = '包裹已录入（#' + created.id + '）。'
    await listPage(1, { ...filters.value })
  })
}

function remove(parcel) {
  if (!window.confirm('确认删除包裹 ' + parcel.code + '？')) return
  return run(async () => {
    await request('/api/admin/parcels/' + parcel.id, undefined, undefined, 'DELETE')
    notice.value = '包裹已删除。'
    await listPage(results.value.page)
  })
}

function addShelf() {
  return run(async () => {
    await request('/api/admin/shelves', { id: newShelf.value.id.trim().toUpperCase() })
    newShelf.value = { id: '' }
    notice.value = '货架已新增。'
    await getShelves()
  })
}

function removeShelf(shelf) {
  if (!window.confirm('确认删除货架 ' + shelf.id + '？')) return
  return run(async () => {
    await request('/api/admin/shelves/' + encodeURIComponent(shelf.id), undefined, undefined, 'DELETE')
    notice.value = '货架已删除。'
    await getShelves()
  })
}

onMounted(refresh)
</script>

<template>
  <main class="shell admin-shell">
    <section class="page-heading">
      <h1>{{ view === 'parcels' ? '包裹管理' : '货架管理' }}</h1>
      <button type="button" class="button secondary" :disabled="busy" @click="refresh">刷新</button>
    </section>
    <p v-if="error" class="notice warning" role="alert">{{ error }}</p>
    <p v-if="notice" class="notice" role="status">{{ notice }}</p>
    <template v-if="view === 'parcels'">
      <section class="panel">
        <h2>录入包裹</h2>
        <form class="admin-form filters" @submit.prevent="addParcel">
          <label>用户名<input v-model.trim="newParcel.username" maxlength="32" placeholder="包裹所属的普通用户" required></label>
          <label>包裹码<input v-model.trim="newParcel.code" maxlength="100" placeholder="面单条码内容" required></label>
          <label>货架<select v-model="newParcel.shelf" required>
            <option v-if="!layout.shelves.length" value="" disabled>请先新增货架</option>
            <option v-for="shelf in layout.shelves" :key="shelf.id" :value="shelf.id">{{ shelf.id }} 货架</option>
          </select></label>
          <label>层<input v-model.trim="newParcel.level" maxlength="2" inputmode="numeric" placeholder="如 3" required></label>
          <label>面单尾号<input v-model.trim="newParcel.suffix" maxlength="4" inputmode="numeric" placeholder="4 位数字" required></label>
          <button class="button primary" :disabled="busy || !layout.shelves.length">录入包裹</button>
        </form>
        <p class="muted compact">包裹码可用手机端扫码读取后回填；货架、层与尾号由管理员手动选择填写。</p>
      </section>
      <section class="panel">
        <h2>查询包裹</h2>
        <form class="admin-form filters" @submit.prevent="run(() => listPage(1, { ...filters }))">
          <label>用户名<input v-model.trim="filters.username" maxlength="32" placeholder="输入用户名"></label>
          <label>货架<select v-model="filters.shelf"><option value="">全部货架</option><option v-for="shelf in layout.shelves" :key="shelf.id" :value="shelf.id">{{ shelf.id }}</option></select></label>
          <label>面单尾号<input v-model.trim="filters.suffix" maxlength="4" inputmode="numeric" placeholder="输入尾号"></label>
          <label>状态<select v-model="filters.status"><option value="">全部状态</option><option v-for="(label, id) in statusLabels" :key="id" :value="id">{{ label }}</option></select></label>
          <button class="button primary" :disabled="busy">查询</button>
          <button type="button" class="button secondary" :disabled="busy" @click="clearFilters">清空</button>
        </form>
        <div v-if="results?.items.length" class="table-wrap" tabindex="0" aria-label="包裹查询结果">
          <table>
            <thead><tr><th>包裹码</th><th>用户名</th><th>货架</th><th>层</th><th>尾号</th><th>状态</th><th>操作</th></tr></thead>
            <tbody>
              <tr v-for="parcel in results.items" :key="parcel.id">
                <td>{{ parcel.code }}</td><td>{{ parcel.username }}</td><td>{{ parcel.shelf }}</td><td>{{ parcel.level }}</td><td>{{ parcel.suffix }}</td><td>{{ statusLabels[parcel.status] }}</td>
                <td><button v-if="parcel.status === 'pending'" type="button" class="button small danger" :disabled="busy" @click="remove(parcel)">删除</button></td>
              </tr>
            </tbody>
          </table>
        </div>
        <p v-else-if="results" class="notice">没有符合条件的包裹。</p>
        <nav v-if="results?.total" class="pagination" aria-label="分页">
          <span>第 {{ results.page }} / {{ pages }} 页 · 共 {{ results.total }} 件</span>
          <button class="button secondary small" type="button" :disabled="busy || results.page === 1" @click="run(() => listPage(results.page - 1))">上一页</button>
          <button class="button secondary small" type="button" :disabled="busy || results.page >= pages" @click="run(() => listPage(results.page + 1))">下一页</button>
        </nav>
      </section>
    </template>
    <template v-else>
      <section class="panel">
        <h2>新增货架</h2>
        <form class="admin-form filters" @submit.prevent="addShelf">
          <label>编号<input v-model="newShelf.id" placeholder="例如 D1" maxlength="4" required></label>
          <button class="button primary" :disabled="busy">新增货架</button>
        </form>
        <p class="muted compact">只需填写编号，例如 D1、A3。新增后即可在录入包裹时选择。</p>
      </section>
      <section class="panel">
        <h2>货架列表</h2>
        <div v-if="layout.shelves.length" class="table-wrap" tabindex="0" aria-label="货架列表">
          <table>
            <thead><tr><th>编号</th><th>待取件</th><th>操作</th></tr></thead>
            <tbody><tr v-for="shelf in layout.shelves" :key="shelf.id">
              <td>{{ shelf.id }}</td><td>{{ shelf.pending }}</td>
              <td><button type="button" class="button small danger" :disabled="busy" @click="removeShelf(shelf)">删除货架</button></td>
            </tr></tbody>
          </table>
        </div>
        <p v-else class="notice">暂无货架。</p>
      </section>
    </template>
  </main>
</template>
