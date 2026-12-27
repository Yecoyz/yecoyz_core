import { useEffect, useState } from 'react'
import { flushSync } from 'react-dom'
import { Interact } from './ui/components/Interact/Interact'
import { fetchNui } from './ui/nui/fetchNui'
import { useNuiEvent } from './ui/nui/useNuiEvent'
import { usePresence } from './ui/nui/usePresence'
import { icon } from './icon'

// The page on the interaction menu's DUI (client/menu.lua): only the menu, the spot always at the same place. The game
// draws the picture on the spot in the world, so the page never hears where that is.
const HEIGHT = 260
const ANCHOR = { x: 12, y: 28 }

export const menuNumber = new URLSearchParams(location.search).get('menu')

interface MenuData {
  target: number
  options: { id: number; label: string; icon?: string }[]
  index: number // Lua counts from 1, the component from 0
  key: string
  showKey?: boolean
}

export default function Menu() {
  const [state, setState] = useState<MenuData | null>(null)
  const [pressed, setPressed] = useState(0)
  const [shown, leaving] = usePresence(state)

  // Drawn at once: every frame spent waiting is seen in the game as lag.
  useNuiEvent<MenuData>('interact:show', (data) =>
    flushSync(() => {
      if (data.target !== state?.target) setPressed(0) // a new menu opens without the blink
      setState(data)
    }),
  )
  useNuiEvent<number>('interact:index', (index) => flushSync(() => setState((s) => (s ? { ...s, index } : s))))
  useNuiEvent('interact:press', () => flushSync(() => setPressed((n) => n + 1)))
  useNuiEvent('interact:hide', () => flushSync(() => setState(null)))

  // The texture has more pixels than the menu is drawn with: the page is enlarged to fill it.
  useEffect(() => {
    document.documentElement.style.setProperty('zoom', String(window.innerHeight / HEIGHT))
    fetchNui('menuReady', { menu: menuNumber })
  }, [])

  if (!shown) return null
  return (
    <Interact
      key={shown.target}
      options={shown.options.map((o) => ({ id: o.id, label: o.label, icon: icon(o.icon) }))}
      index={Math.min(shown.index, shown.options.length) - 1}
      keyName={shown.key}
      showKey={shown.showKey}
      pressed={pressed}
      left={ANCHOR.x}
      top={ANCHOR.y}
      leaving={leaving}
    />
  )
}
