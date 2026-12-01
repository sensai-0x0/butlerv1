import { defineConfig } from 'wxt';
import tailwindcss from '@tailwindcss/vite';
import { ALL_PRESET_ORIGINS } from './src/core/sites';
import { EXTENSION_PUBLIC_KEY } from './src/contracts/identity';

// Least-privilege MV3 manifest. Host access is optional and granted per site by the user.
export default defineConfig({
  srcDir: 'src',
  modules: ['@wxt-dev/module-react'],
  vite: () => ({ plugins: [tailwindcss()] }),
  manifest: {
    name: 'Butler',
    description: 'Notices the workflows you repeat across sites and helps you keep them.',
    minimum_chrome_version: '116',
    permissions: ['storage', 'nativeMessaging', 'scripting', 'activeTab'],
    optional_host_permissions: [...ALL_PRESET_ORIGINS],
    action: { default_title: 'Butler' },
    // Pins the extension ID so Butler for Mac can allow it without a manual paste.
    key: EXTENSION_PUBLIC_KEY,
  },
});
