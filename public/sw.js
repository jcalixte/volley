self.addEventListener("push", (event) => {
  const { title, body, url } = event.data.json()
  event.waitUntil(
    self.registration.showNotification(title, { body, icon: "/icon-192.png", data: { url } }),
  )
})

self.addEventListener("notificationclick", (event) => {
  event.notification.close()
  const url = new URL(event.notification.data.url, self.location.origin).href
  event.waitUntil(
    clients.matchAll({ type: "window", includeUncontrolled: true }).then((windows) => {
      const open = windows.find((w) => new URL(w.url).origin === self.location.origin)
      if (!open) return clients.openWindow(url)
      // navigate() rejects on a window this worker does not control (first visit,
      // tab left open since before install) and resolves null cross-origin.
      return open.navigate(url).then(
        (w) => (w ? w.focus() : clients.openWindow(url)),
        () => clients.openWindow(url),
      )
    }),
  )
})
