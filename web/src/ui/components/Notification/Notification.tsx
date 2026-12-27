import { useLayoutEffect, useRef, type ReactNode } from 'react'
import { cx } from '../../nui/cx'
import type { Tone } from '../Panel/Panel'
import './notification.css'

/** How long a note takes to leave: slide out, then the ones under it move up. Remove it this long after setting `leaving`. */
export const NOTIFICATION_LEAVE_MS = 520

// Not the end of a sentence: "kl. 14", "nr. 3".
const SHORT = /(?:^|\s)(?:kl|nr|ca|tel|st|dr|mr|mrs|no|resp|bl\.a|t\.ex|\p{L})\.$/iu
const LONG = 70

// "Your hands are full. Put the box down first." -> what happened, and what to do about it.
function split(text: string): [string, string] {
  const ends = /[.!?]\s+(?=[\p{Lu}\d$])/gu
  for (let m = ends.exec(text); m; m = ends.exec(text)) {
    const first = text.slice(0, m.index + 1)
    if (first.length > LONG) break
    if (!SHORT.test(first)) return [first, text.slice(m.index + m[0].length)]
  }
  return [text, '']
}

const noStop = (text: string) => (/[^.]\.$/.test(text) ? text.slice(0, -1) : text)

// Sums and other numbers stand out in the small text: 4 500 kr, $1,500, 12 min, 21:14.
const NUMBER = /((?<![\p{L}\d])\$?\d+(?:[ \u00a0.,]\d{3})*(?:[.,:]\d+)*(?:[ \u00a0]?(?:kr|km|min|%))?(?![\p{L}\d]))/gu
const marked = (text: string) => text.split(NUMBER).map((part, i) => (i % 2 ? <b key={i}>{part}</b> : part))

// A notification: the ring from the hud with the icon in it, then what happened in white and the rest under it. The ring is
// the time that is left. Only the ring and the icon have the colour of the meaning (accent = info, success, warn, danger).
// A text without a title is split after its first sentence. `count` shows ×3 when the same message came again: raise it on
// the note that is up instead of adding another; the ring starts over.
export function Notification({
  tone = 'accent',
  title,
  icon,
  count = 1,
  duration,
  leaving,
  children,
}: {
  tone?: Tone
  title?: ReactNode
  icon?: ReactNode
  count?: number
  /** ms the note stays. Without it the ring stays full. */
  duration?: number
  leaving?: boolean
  children: ReactNode
}) {
  const slot = useRef<HTMLDivElement>(null)

  // The room it took closes after it has slid out, so the ones under it glide up.
  useLayoutEffect(() => {
    const el = slot.current
    if (!el || !leaving) return
    el.style.height = `${el.offsetHeight}px`
    void el.offsetHeight
    el.style.height = '0px'
    el.style.marginBottom = '0px'
  }, [leaving])

  let head = title
  let text = children
  if (typeof children === 'string') {
    if (title) text = marked(children)
    else {
      const [first, rest] = split(children)
      head = noStop(first)
      text = rest && marked(rest)
    }
  } else if (!title) {
    head = children
    text = undefined
  }

  return (
    <div ref={slot} className="notification-slot">
      <div className={cx('notification', `notification-${tone}`, leaving && 'notification-leaving')}>
        <span className="notification-ring">
          <svg className="notification-time" viewBox="0 0 38 38">
            <circle cx="19" cy="19" r="15.5" />
            <circle
              key={count}
              cx="19"
              cy="19"
              r="15.5"
              pathLength={100}
              transform="rotate(-90 19 19)"
              style={duration ? { animation: `notification-time ${duration}ms linear both` } : undefined}
            />
          </svg>
          <span className="notification-icon">{icon}</span>
        </span>
        <span className="notification-text">
          <span className={cx('notification-title', typeof head === 'string' && head.length > LONG && 'long')}>{head}</span>
          {text && <span className="notification-message">{text}</span>}
        </span>
        {count > 1 && (
          <span className="notification-count">
            <i key={`flash${count}`} className="notification-flash" />
            {count > 2 && (
              <span key={`old${count}`} className="notification-number old">
                ×{count - 1}
              </span>
            )}
            <span key={count} className="notification-number">
              ×{count}
            </span>
          </span>
        )}
      </div>
    </div>
  )
}

// Column of Notifications fixed to the top-right corner. Newest at the bottom. Remove each one after a few seconds
// (set `leaving` first, and remove it NOTIFICATION_LEAVE_MS later).
export function NotificationStack({ children }: { children: ReactNode }) {
  return <div className="notification-stack">{children}</div>
}
