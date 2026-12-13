// Signs in over the WebSocket the page uses and prints one JSON line per attempt:
// { name, signedIn, campaigns }. Run in a container that shares the server's network.
//
//   node login.mjs <url> <name> <password> [<name> <password> ...]
//
// A request is `{"id","action","params"}`; the reply is `r` followed by `{"id","result"}`.
// A sign-in that fails answers `result: null`.

const [url, ...pairs] = process.argv.slice(2)
const TIMEOUT_MS = 10_000

function signIn(name, password) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url)
    const timer = setTimeout(() => {
      ws.close()
      reject(new Error(`no reply for ${name}`))
    }, TIMEOUT_MS)
    ws.addEventListener('open', () => {
      ws.send(JSON.stringify({ id: 1, action: 'accountLogin', params: { email: name, password, remember: false } }))
    })
    ws.addEventListener('message', (event) => {
      if (typeof event.data !== 'string' || !event.data.startsWith('r')) return
      const { id, result } = JSON.parse(event.data.slice(1))
      if (id !== 1) return
      clearTimeout(timer)
      ws.close()
      resolve({ name, signedIn: result !== null && typeof result === 'object', campaigns: Array.isArray(result?.games) ? result.games.length : null })
    })
    ws.addEventListener('error', () => {
      clearTimeout(timer)
      reject(new Error(`socket error for ${name}`))
    })
  })
}

for (let i = 0; i < pairs.length; i += 2) {
  console.log(JSON.stringify(await signIn(pairs[i], pairs[i + 1])))
}
