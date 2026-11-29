<script setup lang="ts">
import { computed, onMounted, ref } from "vue"
import { follow, followed, pushKey, pushSupport, unfollow, type PushError } from "@/lib/push"
import TablerIcon from "@/components/TablerIcon.vue"

const props = defineProps<{
  /** Picked championship keys; none means the whole club. */
  competitions: string[]
  labels: Record<string, string>
}>()

const ICONS = {
  bell: [
    "M10 5a2 2 0 1 1 4 0a7 7 0 0 1 4 6v3a4 4 0 0 0 2 3h-16a4 4 0 0 0 2 -3v-3a7 7 0 0 1 4 -6",
    "M9 17v1a3 3 0 0 0 6 0v-1",
  ],
  bellRingingFilled: [
    "M17.451 2.344a1 1 0 0 1 1.41 -.099a12.05 12.05 0 0 1 3.048 4.064a1 1 0 1 1 -1.818 .836a10.05 10.05 0 0 0 -2.54 -3.39a1 1 0 0 1 -.1 -1.41z",
    "M5.136 2.245a1 1 0 0 1 1.312 1.51a10.05 10.05 0 0 0 -2.54 3.39a1 1 0 1 1 -1.817 -.835a12.05 12.05 0 0 1 3.045 -4.065z",
    "M14.235 19c.865 0 1.322 1.024 .745 1.668a3.992 3.992 0 0 1 -2.98 1.332a3.992 3.992 0 0 1 -2.98 -1.332c-.552 -.616 -.158 -1.579 .634 -1.661l.11 -.006h4.471z",
    "M12 2c1.358 0 2.506 .903 2.875 2.141l.046 .171l.008 .043a8.013 8.013 0 0 1 4.024 6.069l.028 .287l.019 .289v2.931l.021 .136a3 3 0 0 0 1.143 1.847l.167 .117l.162 .099c.86 .487 .56 1.766 -.377 1.864l-.116 .006h-16c-1.028 0 -1.387 -1.364 -.493 -1.87a3 3 0 0 0 1.472 -2.063l.021 -.143l.001 -2.97a8 8 0 0 1 3.821 -6.454l.248 -.146l.01 -.043a3.003 3.003 0 0 1 2.562 -2.29l.182 -.017l.176 -.004z",
  ],
  plus: ["M12 5l0 14", "M5 12l14 0"],
  x: ["M18 6l-12 12", "M6 6l12 12"],
}

const support = pushSupport()
const serverKey = ref<string | null>(null)
const shown = ref(false)
const blocked = ref(false)
const following = ref<string[] | "club" | null>(null)
const busy = ref(false)
const error = ref<string | null>(null)

onMounted(async () => {
  if (support === "unsupported") return
  try {
    serverKey.value = await pushKey()
  } catch {
    return
  }
  if (!serverKey.value) return
  shown.value = true
  if (support !== "supported") return
  blocked.value = Notification.permission === "denied"
  if (blocked.value) return
  try {
    following.value = await followed()
  } catch {
    error.value = "Impossible de lire vos rappels pour l'instant."
  }
})

const label = (key: string) => props.labels[key] ?? key

const agendaLabel = computed(
  () => props.competitions.map(label).join(" + ") || "Toutes les équipes",
)

const canAddShown = computed(() => {
  const current = following.value
  if (!Array.isArray(current)) return false
  if (!props.competitions.length) return true
  return props.competitions.some((key) => !current.includes(key))
})

// Buttons stay enabled while busy: a disabled button loses focus, and the CSS
// dropdown closes before the error line can show.
async function run(failure: string, action: () => Promise<string[] | "club" | null>) {
  if (busy.value) return
  busy.value = true
  error.value = null
  try {
    following.value = await action()
  } catch (cause) {
    const status = (cause as Partial<PushError>).status
    if (Notification.permission === "denied") blocked.value = true
    else if (status === 0) error.value = "Autorisez les notifications pour recevoir les rappels."
    else if (status === 429) error.value = "Trop de demandes, réessayez dans une minute."
    else error.value = failure
  } finally {
    busy.value = false
  }
}

const ACTIVATE_FAILED = "Impossible d'activer les rappels pour l'instant."
const CHANGE_FAILED = "Impossible de modifier les rappels pour l'instant."

// No championship sent means the whole club, which then covers anything shown.
async function subscribe(keys: string[]) {
  await follow(keys, serverKey.value ?? "")
  return keys.length ? keys : "club"
}

function activate() {
  run(ACTIVATE_FAILED, () => subscribe([...props.competitions]))
}

function addShown() {
  const current = following.value
  if (!Array.isArray(current)) return
  const keys = props.competitions.length ? [...new Set([...current, ...props.competitions])] : []
  run(CHANGE_FAILED, () => subscribe(keys))
}

function remove(key: string) {
  const current = following.value
  const rest = Array.isArray(current) ? current.filter((k) => k !== key) : []
  run(CHANGE_FAILED, async () => {
    if (rest.length) return subscribe(rest)
    await unfollow()
    return null
  })
}
</script>

<template>
  <div v-if="shown" class="dropdown dropdown-end max-sm:w-full">
    <div
      tabindex="0"
      role="button"
      class="btn h-11 btn-outline max-sm:w-full"
      :class="blocked && 'text-base-content/60'"
    >
      <TablerIcon
        v-if="following"
        class="size-5 text-primary"
        filled
        :paths="ICONS.bellRingingFilled"
      />
      <TablerIcon v-else class="size-5" :paths="ICONS.bell" />
      {{ following ? "Rappels activés" : "Rappels de match" }}
    </div>
    <div
      tabindex="0"
      class="dropdown-content z-10 w-80 max-w-[calc(100vw-2rem)] rounded-box bg-base-100 p-2 shadow-lg ring-1 ring-base-300"
    >
      <p v-if="support === 'ios-install'" class="p-2 text-sm">
        Sur iPhone, ajoutez d'abord le site à l'écran d'accueil (Partager → Sur l'écran d'accueil).
      </p>

      <p v-else-if="blocked" class="p-2 text-sm">
        Les notifications sont bloquées pour ce site dans les réglages du navigateur.
      </p>

      <template v-else>
        <p class="px-2 pt-1 pb-2 text-xs text-base-content/70">
          La veille de chaque match à 11:00.
        </p>

        <template v-if="following">
          <ul class="flex flex-col">
            <li
              v-for="key in following === 'club' ? ['club'] : following"
              :key="key"
              class="flex min-h-11 items-center gap-2 pl-2"
            >
              <span class="flex-1 text-sm">
                {{ key === "club" ? "Toutes les équipes" : label(key) }}
              </span>
              <button
                type="button"
                class="btn btn-square btn-ghost btn-sm"
                :aria-label="`Retirer ${key === 'club' ? 'Toutes les équipes' : label(key)}`"
                :aria-disabled="busy"
                @click="remove(key)"
              >
                <TablerIcon class="size-4" :paths="ICONS.x" />
              </button>
            </li>
          </ul>
          <ul v-if="canAddShown" class="menu w-full p-0 pt-1">
            <li>
              <button type="button" :aria-disabled="busy" @click="addShown">
                <TablerIcon class="size-5" :paths="ICONS.plus" />
                Ajouter les championnats affichés
              </button>
            </li>
          </ul>
        </template>

        <ul v-else class="menu w-full p-0">
          <li>
            <button type="button" class="items-start" :aria-disabled="busy" @click="activate">
              <TablerIcon class="mt-0.5 size-5 shrink-0" :paths="ICONS.bell" />
              <span class="text-left">Activer pour {{ agendaLabel }}</span>
            </button>
          </li>
        </ul>
      </template>

      <p v-if="error" role="alert" class="px-2 pt-2 text-xs text-error">{{ error }}</p>
    </div>
  </div>
</template>
