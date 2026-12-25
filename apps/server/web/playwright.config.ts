import { defineConfig, devices } from '@playwright/test'

export default defineConfig({
    testDir: 'e2e',
    forbidOnly: !!process.env.CI,
    // One database, and a count of tries for each address.
    workers: 1,
    use: {
        ...devices['Desktop Chrome'],
        baseURL: 'http://localhost:5160',
        trace: 'retain-on-failure',
    },
    webServer: {
        command: 'e2e/server',
        url: 'http://localhost:5160',
        timeout: 240_000,
    },
})
