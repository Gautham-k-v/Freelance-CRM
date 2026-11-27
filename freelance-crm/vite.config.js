import react, { reactCompilerPreset } from '@vitejs/plugin-react'
import babel from '@rolldown/plugin-babel'
import { defineConfig } from 'vite'

// GitHub Pages serves this project at /Freelance-CRM/. Local dev stays at /.
const base = process.env.GITHUB_ACTIONS ? "/Freelance-CRM/" : "/"

// https://vite.dev/config/
export default defineConfig({
  base,
  plugins: [
    react(),
    babel({ presets: [reactCompilerPreset()] })
  ],
})
