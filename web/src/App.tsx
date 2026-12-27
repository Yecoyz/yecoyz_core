import { useCallback, useEffect, useRef, useState } from 'react'
import { ControlsCard, type ControlRow } from './ui/components/Hud/Hud'
import { Notification, NotificationStack, NOTIFICATION_LEAVE_MS } from './ui/components/Notification/Notification'
import type { Tone } from './ui/components/Panel/Panel'
import { fetchNui } from './ui/nui/fetchNui'
import { useNuiEvent } from './ui/nui/useNuiEvent'
import { usePresence } from './ui/nui/usePresence'
import { icon } from './icon'

const DURATION = 5000
const MAX_NOTES = 5

// Lua notification types -> the tone, and the icon a notification gets when it has no icon of its own.
const tones: Record<string, Tone> = { info: 'accent', success: 'success', error: 'danger', warning: 'warn' }
const typeIcons: Record<string, string> = { info: 'info', success: 'circle-check', error: 'circle-x', warning: 'triangle-alert' }

interface NotifyData {
  id: number
  message: string
  type?: string
  title?: string
  icon?: string
  duration?: number
}

interface Note extends NotifyData {
  leaving?: boolean
  count: number
}

function Notifications() {
  const [notes, setNotes] = useState<Note[]>([])

  // What is up now: the message -> its note. The same message again counts up (x3) and starts its time over.
  const up = useRef(new Map<string, { id: number; timer: number }>())

  const remove = useCallback((id: number) => {
    setNotes((all) => all.map((n) => (n.id === id ? { ...n, leaving: true } : n)))
    setTimeout(() => setNotes((all) => all.filter((n) => n.id !== id)), NOTIFICATION_LEAVE_MS)
  }, [])

  useNuiEvent<NotifyData>('notify', (data) => {
    const key = [data.type, data.title, data.message].join('|')
    const before = up.current.get(key)
    if (before) window.clearTimeout(before.timer)
    const id = before?.id ?? data.id
    const timer = window.setTimeout(() => {
      up.current.delete(key)
      remove(id)
    }, data.duration || DURATION)
    up.current.set(key, { id, timer })
    setNotes((all) =>
      all.some((n) => n.id === id)
        ? all.map((n) => (n.id === id ? { ...n, count: n.count + 1 } : n))
        : [...all, { ...data, id, count: 1 }],
    )

    // No room for more: the oldest one leaves early.
    if (up.current.size > MAX_NOTES) {
      const [oldest, note] = [...up.current][0]
      window.clearTimeout(note.timer)
      up.current.delete(oldest)
      remove(note.id)
    }
  })

  return (
    <NotificationStack>
      {notes.map((n) => {
        const type = n.type && tones[n.type] ? n.type : 'info'
        return (
          <Notification key={n.id} tone={tones[type]} title={n.title} icon={icon(n.icon) ?? icon(typeIcons[type])} count={n.count} duration={n.duration || DURATION} leaving={n.leaving}>
            {n.message}
          </Notification>
        )
      })}
    </NotificationStack>
  )
}

interface ControlsData {
  title?: string
  rows: ControlRow[]
}

function Controls() {
  const [state, setState] = useState<ControlsData | null>(null)
  const [shown, leaving] = usePresence(state)

  useNuiEvent<ControlsData>('controls:set', setState)
  useNuiEvent('controls:hide', () => setState(null))

  if (!shown) return null
  return <ControlsCard title={shown.title} rows={shown.rows} leaving={leaving} />
}

export default function App() {
  // Lua queues messages until the page says it is ready.
  useEffect(() => {
    fetchNui('ready')
  }, [])

  return (
    <>
      <Notifications />
      <Controls />
    </>
  )
}
