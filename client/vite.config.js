import { defineConfig, loadEnv } from 'vite';
import react from '@vitejs/plugin-react';

// vite.config.js 자체는 브라우저가 아니라 Node에서 실행되기 때문에
// import.meta.env가 아니라 loadEnv로 .env 값을 직접 읽어와야 한다.
export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, process.cwd(), '');

  return {
    plugins: [react()],
    server: {
      port: 5173,
      proxy: {
        '/api': {
          target: env.VITE_API_PROXY_TARGET || 'http://localhost:80',
          changeOrigin: true,
        },
      },
    },
  };
});
