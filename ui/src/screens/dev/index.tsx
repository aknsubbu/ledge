import Procs from './Procs'
import Repos from './Repos'
import Servers from './Servers'
import Stats from './Stats'
import './dev.css'

// Dev screen: system stat tiles, then processes, servers and repos at risk.
export default function Screen() {
  return (
    <section id="dev" className="on">
      <Stats />
      <div className="two">
        <Procs />
        <Servers />
        <Repos />
      </div>
    </section>
  )
}
