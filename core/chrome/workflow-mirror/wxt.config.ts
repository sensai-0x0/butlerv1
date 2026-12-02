import { defineConfig } from 'wxt';
import tailwindcss from '@tailwindcss/vite';
import { ALL_PRESET_ORIGINS } from './src/core/sites';
import { EXTENSION_PUBLIC_KEY } from './src/contracts/identity';

const OPTIONAL_HOSTS = Array.from(new Set(['https://*.notion.so/*', ...ALL_PRESET_ORIGINS]));

// Least-privilege MV3 manifest. Host access is optional and granted per site by the user.
export default defineConfig({
  srcDir: 'src',
  modules: ['@wxt-dev/module-react'],
  vite: () => ({ plugins: [tailwindcss()] }),
  manifest: {
    name: 'Butler',
    description: 'Notices the workflows you repeat across sites and helps you keep them.',
    minimum_chrome_version: '116',
    permissions: ['activeTab', 'scripting', 'sidePanel', 'contextMenus', 'storage', 'nativeMessaging'],
    optional_host_permissions: OPTIONAL_HOSTS,
    action: { default_title: 'Start workflow' },
    commands: {
      _execute_action: {
        suggested_key: {
          default: 'Alt+Shift+B',
          mac: 'MacCtrl+Shift+B',
        },
        description: 'Start workflow',
      },
    },
    // Pins the extension ID so Butler for Mac can allow it without a manual paste.
    key: EXTENSION_PUBLIC_KEY,
  },
});
