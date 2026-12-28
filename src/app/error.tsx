'use client'

import { useEffect } from 'react'

export default function Error({
  error,
  reset,
}: {
  error: Error & { digest?: string }
  reset: () => void
}) {
  useEffect(() => {
    console.error(error)
  }, [error])

  return (
    // Sits above the route group layouts, so it has to bring its own document.
    <html lang="en">
      <body>
        <div style={{ padding: '2rem', textAlign: 'center', color: 'white' }}>
          <h1>Something went wrong!</h1>
          <p>{error.message}</p>
          <button
            onClick={() => reset()}
            style={{
              padding: '0.5rem 1rem',
              marginTop: '1rem',
              cursor: 'pointer',
            }}>
            Try again
          </button>
        </div>
      </body>
    </html>
  )
}
