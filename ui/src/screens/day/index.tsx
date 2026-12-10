import { FocusTimer } from './FocusTimer'
import { Schedule } from './Schedule'
import { Tasks } from './Tasks'
import './day.css'

// Day screen: today's schedule and reminders, with the focus timer.
export default function Screen() {
  return (
    <section id="day" className="on">
      <Schedule />
      <Tasks />
      <FocusTimer />
    </section>
  )
}
