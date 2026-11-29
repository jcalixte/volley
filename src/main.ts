import { createApp } from "vue"
import "./style.css"
import App from "./App.vue"

createApp(App).mount("#app")

if ("serviceWorker" in navigator) {
  navigator.serviceWorker.register("/sw.js").catch((error: unknown) => {
    console.warn("service worker registration failed", error)
  })
}
