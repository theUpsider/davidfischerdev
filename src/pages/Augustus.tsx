'use client'
import { useEffect } from 'react'
import { useSplitContentDispatch } from '../components/SplitContentContext'

const Augustus = () => {
  const { setUpperContent, setLowerContent } = useSplitContentDispatch()

  useEffect(() => {
    const upperContent = (
      <div
        style={{
          overflow: 'scroll',
          height: '100%',
          paddingLeft: '1.5rem',
          paddingRight: '1.5rem',
          transition: 'all 0.5s ease'
        }}>
        <h1>AUGUSTUS //</h1>
        <p>Augustus is my personal AI assistant. It works behind the scenes on my behalf, mostly by preparing drafts and looking things up.</p>
        <p>Augustus runs on a fork of the OpenClaw assistant platform that I set up and maintain myself.</p>
        <p>
          Most of its output comes from autonomous agents. Augustus hands the parts of a task to agents and collects
          their results. The results are reviewed before they reach me.
        </p>
        <p>Errors happen. A figure, a date or a quotation can be wrong even after a review.</p>
        <p>Treat anything Augustus writes as a first draft from a careful assistant.</p>
        <p>
          For anything that matters, the fastest route is to reach me directly:{' '}
          <a href="/contact">contact page</a>.
        </p>
      </div>
    )

    const lowerContent = (
      <div style={{ padding: '20px 1.5rem' }}>
        <h2>Working with Augustus</h2>

        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: '2rem',
            marginTop: '1rem'
          }}>
          <div
            style={{
              padding: '1rem',
              border: '1px solid #484a4d',
              borderRadius: '4px'
            }}>
            <h3>Ask</h3>
            <p>You can put a question or a task to Augustus. It asks back when something is unclear.</p>
          </div>

          <div
            style={{
              padding: '1rem',
              border: '1px solid #484a4d',
              borderRadius: '4px'
            }}>
            <h3>Check</h3>
            <p>A figure or a date is worth a look at its source, or a question to me.</p>
          </div>

          <div
            style={{
              padding: '1rem',
              border: '1px solid #484a4d',
              borderRadius: '4px'
            }}>
            <h3>Escalate</h3>
            <p>
              For decisions and anything official, contact me. Augustus is a helper and does not commit me to
              anything.
            </p>
          </div>

          <div
            style={{
              padding: '1rem',
              border: '1px solid #484a4d',
              borderRadius: '4px'
            }}>
            <h3>Limits</h3>
            <p>Augustus has no opinions of its own and does not act as me. It prepares work; the decisions stay with me.</p>
          </div>
        </div>
      </div>
    )

    setUpperContent(upperContent)
    setLowerContent(lowerContent)

    return () => {
      setUpperContent(null)
      setLowerContent(null)
    }
  }, [setUpperContent, setLowerContent])

  return null
}

export default Augustus
