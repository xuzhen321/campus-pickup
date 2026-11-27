<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import { request } from './pickup'

const props = defineProps({ view: String, username: String })
const emit = defineEmits(['navigate'])

const dataset = ref(null)
const setupError = ref('')
const parcels = ref([])
const loading = ref(false)
const forecast = ref(null)
const forecastError = ref('')
const predicting = ref(false)
const day = ref('')
const earliest = ref('10:00')
const latest = ref('23:59')
const selectedTime = ref('')
const sortMode = ref('wait')
const visit = ref({ inside: false, enter_at: null, minutes: null })
const visitBusy = ref(false)
const visitNote = ref('')
let forecastRequest

// 「从现在这一刻」往前取最近的半小时：15:58 → 15:30，17:00 → 17:00
function floorHalfHour(value) {
  const [hour, minute] = String(value || '00:00').split(':').map(Number)
  const total = (hour || 0) * 60 + (minute || 0)
  const floored = Math.floor(total / 30) * 30
  return `${String(Math.floor(floored / 60)).padStart(2, '0')}:${String(floored % 60).padStart(2, '0')}`
}

const station = computed(() => dataset.value?.station)
const candidates = computed(() => forecast.value?.candidates ?? [])
const sortedCandidates = computed(() => {
  const list = candidates.value
  return sortMode.value === 'time' ? [...list].sort((left, right) => left.time.localeCompare(right.time)) : list
})
// /api/parcels/mine 只返回待取件包裹，接口不带 status 字段。
const pending = computed(() => parcels.value)
const selectedForecast = computed(() => forecast.value?.candidates.find(candidate => candidate.time === selectedTime.value))
const pickedDays = computed(() => hoursForDate(day.value))
const shelfGroups = computed(() => {
  const groups = new Map()
  for (const parcel of pending.value) {
    if (!groups.has(parcel.shelf)) groups.set(parcel.shelf, [])
    groups.get(parcel.shelf).push(parcel)
  }
  return [...groups.entries()]
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([shelf, items]) => ({
      shelf,
      parcels: items.sort((left, right) => Number(left.level ?? 0) - Number(right.level ?? 0)),
    }))
})

let refreshRequest

function hoursForDate(value) {
  if (!value || !station.value) return ['', '']
  const weekday = new Date(`${value}T12:00:00+08:00`).getUTCDay()
  return station.value.operating_hours[weekday === 0 || weekday === 6 ? 'weekend' : 'weekday']
}

async function refresh() {
  if (refreshRequest) return
  const controller = new AbortController()
  refreshRequest = controller
  loading.value = true
  try {
    const [stationData, records] = await Promise.all([
      request('/api/station', undefined, controller.signal),
      request('/api/parcels/mine', undefined, controller.signal),
    ])
    dataset.value = stationData
    parcels.value = records
    setupError.value = ''
    await loadVisit()
  } catch (error) {
    if (!controller.signal.aborted) setupError.value = error.message
  } finally {
    if (!controller.signal.aborted) loading.value = false
    refreshRequest = undefined
  }
}

async function loadVisit() {
  try {
    visit.value = await request('/api/gate/status')
  } catch {
    visit.value = { inside: false, enter_at: null, minutes: null }
  }
}

async function checkIn() {
  visitBusy.value = true
  try {
    const result = await request('/api/gate/enter', {})
    visitNote.value = result.reused ? '你已经在这个时段进过站了。' : '已记录进站时间。'
    await loadVisit()
  } catch (error) {
    visitNote.value = error.message
  } finally {
    visitBusy.value = false
  }
}

async function checkOut() {
  visitBusy.value = true
  try {
    const result = await request('/api/gate/exit', {})
    visitNote.value = `已记录离站，本次在场 ${result.dwell_minutes} 分钟。`
    await loadVisit()
  } catch (error) {
    visitNote.value = error.message
  } finally {
    visitBusy.value = false
  }
}

async function initialize() {
  await refresh()
  if (!dataset.value || day.value) return
  const now = dataset.value.current_time
  const todayOpen = hoursForDate(dataset.value.today)
  const dayIsToday = now < todayOpen[1]
  day.value = dayIsToday ? dataset.value.today : dataset.value.tomorrow
  const opening = hoursForDate(day.value)[0]
  // 最早到站默认取「当前时间的上一个半点」，不早于开门时间；最晚到站默认到当天结束
  const nearest = floorHalfHour(now)
  earliest.value = dayIsToday && nearest > opening ? nearest : opening
  latest.value = '23:59'
  if (props.view === 'forecast') {
    await nextTick()
    getForecast()
  }
}

watch(() => props.view, next => {
  if (next === 'forecast' && !forecast.value && !predicting.value && day.value) getForecast()
})

async function getForecast() {
  forecastRequest?.abort()
  const controller = new AbortController()
  forecastRequest = controller
  predicting.value = true
  forecastError.value = ''
  forecast.value = null
  try {
    forecast.value = await request('/api/forecasts', {
      day: day.value, earliest: earliest.value, latest: latest.value, excluded_ids: [],
    }, controller.signal)
    selectedTime.value = forecast.value.candidates[0]?.time ?? ''
  } catch (error) {
    if (!controller.signal.aborted) forecastError.value = error.message
  } finally {
    if (forecastRequest === controller) predicting.value = false
  }
}

function shorterWait(option) {
  if (!forecast.value?.now) return ''
  const minutes = Math.round((forecast.value.now.wait_minutes - option.wait_minutes) * 10) / 10
  if (minutes > 0) return `比现在预计少等 ${minutes} 分钟`
  if (minutes < 0) return `比现在预计多等 ${-minutes} 分钟`
  return '与现在预计等待相同'
}

watch([day, earliest, latest], () => {
  forecastRequest?.abort()
  forecast.value = null
  forecastError.value = ''
})

onMounted(initialize)
onUnmounted(() => {
  forecastRequest?.abort()
  refreshRequest?.abort()
})
</script>

<template>
  <main class="shell">
    <section v-if="setupError" class="panel startup">
      <h1>暂时无法加载</h1><p>{{ setupError }}</p><button type="button" class="button primary" @click="initialize">重试</button>
    </section>
    <div v-else-if="!dataset" class="panel startup" role="status">正在加载驿站数据…</div>

    <template v-else-if="view === 'mine'">
      <section class="page-heading">
        <div>
          <h1>我的待取包裹</h1>
          <p>按货架整理，共 {{ pending.length }} 件待取。</p>
        </div>
        <button type="button" class="button secondary" :disabled="loading" @click="refresh">{{ loading ? '正在刷新…' : '刷新' }}</button>
      </section>

      <section class="panel gate-panel" aria-labelledby="gate-heading">
        <div class="panel-heading">
          <div>
            <h2 id="gate-heading">进出站打卡</h2>
            <p class="muted">进站刷一次卡、离站刷一次卡，系统就知道你这次在场里待了多久。</p>
          </div>
          <span class="gate-state" :class="{ inside: visit.inside }">{{ visit.inside ? '在场内' : '未进站' }}</span>
        </div>
        <div class="gate-actions">
          <button type="button" class="button primary" :disabled="visitBusy || visit.inside" @click="checkIn">
            {{ visit.inside ? '已进站' : '到站打卡' }}
          </button>
          <button type="button" class="button secondary" :disabled="visitBusy || !visit.inside" @click="checkOut">离站打卡</button>
          <p v-if="visit.inside" class="muted">已进站 {{ visit.minutes }} 分钟（{{ String(visit.enter_at).slice(11, 16) }}）</p>
          <p v-else-if="visitNote" class="muted">{{ visitNote }}</p>
        </div>
      </section>

      <section class="panel list-panel" aria-labelledby="list-heading">
        <div class="panel-heading">
          <div><h2 id="list-heading">待取清单</h2><p class="muted">到站后按货架查找，离站前到出口核验。</p></div>
        </div>
        <div v-if="!pending.length" class="empty-list">
          <h3>暂无待取包裹</h3><p class="muted">包裹入库后会自动显示在这里。</p>
        </div>
        <div v-else class="groups">
          <div v-for="group in shelfGroups" :key="group.shelf" class="group group-open">
            <div class="group-heading static">
              <span class="stop-number">{{ group.shelf }}</span>
              <span class="group-name"><strong>{{ group.shelf }} 货架</strong><small>{{ group.parcels.length }} 件</small></span>
            </div>
            <div class="group-content">
              <article v-for="parcel in group.parcels" :key="parcel.id" class="parcel">
                <div class="parcel-top">
                  <div>
                    <strong>{{ parcel.level ? `第 ${Number(parcel.level)} 层` : '层号待确认' }}</strong>
                    <span v-if="parcel.suffix" class="parcel-tail">尾号 {{ parcel.suffix }}</span>
                    <p>{{ parcel.code }}</p>
                  </div>
                </div>
              </article>
            </div>
          </div>
        </div>
      </section>
    </template>

    <template v-else>
      <section class="page-heading forecast-heading">
        <div><h1>什么时候去取件</h1><p>比较可到站时段的预计等待时间。</p></div>
        <button type="button" class="button secondary" @click="emit('navigate', 'mine')">查看待取包裹</button>
      </section>
      <div class="workspace forecast-workspace">
        <section class="panel forecast-panel" aria-labelledby="forecast-title">
          <div class="panel-heading"><div><h2 id="forecast-title">选择到站时间范围</h2><p class="muted">营业时间 {{ pickedDays[0] }}–{{ pickedDays[1] }}</p></div></div>
          <form class="forecast-form" @submit.prevent="getForecast">
            <label>到站日期<input v-model="day" type="date" :min="dataset.today" :disabled="predicting" required></label>
            <div class="field-row">
              <label>最早到站<input v-model="earliest" type="time" :disabled="predicting" required></label>
              <label>最晚到站<input v-model="latest" type="time" :disabled="predicting" required></label>
            </div>
            <button type="submit" class="button primary full" :disabled="predicting">{{ predicting ? '正在查询…' : '比较到站时段' }}</button>
          </form>
          <div v-if="forecastError" class="notice warning" role="alert">{{ forecastError }}</div>
          <div v-if="forecast && selectedForecast" class="timing-summary">
            <h3>{{ selectedForecast.time }} 到站</h3>
            <div class="timing-row"><span>预计排队</span><strong>{{ selectedForecast.wait_minutes }} 分钟</strong></div>
            <div class="timing-row"><span>找件与核验</span><span>{{ selectedForecast.service_minutes }} 分钟</span></div>
            <p v-if="selectedForecast.may_finish_after_close" class="notice warning">预计离站时间可能晚于关门，建议提前到站。</p>
          </div>
        </section>
        <section class="panel options-panel" aria-labelledby="candidate-title">
          <div class="panel-heading">
            <div>
              <h2 id="candidate-title">可选到站时段</h2>
              <p class="muted">{{ sortMode === 'wait' ? '按预计等待从短到长排列。' : '按时间先后顺序排列。' }}</p>
            </div>
          </div>
          <div class="sort-switch" role="group" aria-label="排序方式">
            <button type="button" class="sort-option" :class="{ 'sort-active': sortMode === 'wait' }" :aria-pressed="sortMode === 'wait'" @click="sortMode = 'wait'">按等待时间</button>
            <button type="button" class="sort-option" :class="{ 'sort-active': sortMode === 'time' }" :aria-pressed="sortMode === 'time'" @click="sortMode = 'time'">按时间顺序</button>
          </div>
          <div v-if="predicting" class="notice" role="status">正在比较可用时段…</div>
          <div v-else-if="forecast?.message" class="notice" role="status">{{ forecast.message }}</div>
          <div v-else-if="!forecast" class="notice">选择日期与时间范围后查询。</div>
          <div v-if="candidates.length" class="forecast-options">
            <button v-for="(option, index) in sortedCandidates" :key="option.time" type="button" class="slot-option" :class="{ 'slot-selected': selectedTime === option.time }" :aria-pressed="selectedTime === option.time" @click="selectedTime = option.time">
              <span class="slot-copy"><strong>{{ option.time }}</strong><span v-if="sortMode === 'wait' && index === 0" class="tag">等待最短</span><small>{{ shorterWait(option) || option.basis }}</small></span>
              <span class="slot-measure"><strong>{{ option.wait_minutes }} <small>分钟</small></strong><small>常见 {{ option.usual_low_minutes }}–{{ option.usual_high_minutes }} 分钟</small></span>
            </button>
          </div>
          <p v-if="forecast?.latest_sample" class="muted forecast-source">基于合成历史观测 · 样本截至 {{ forecast.latest_sample }}。</p>
        </section>
      </div>
    </template>
    <p v-if="dataset" class="data-footer"><span class="data-dot"></span>课程原型 · 合成数据</p>
  </main>
</template>
