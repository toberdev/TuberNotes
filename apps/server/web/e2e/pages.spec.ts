import { expect, test } from '@playwright/test'

const pages = [
    ['/', 'The notebook you kept asking for.'],
    ['/move-from-goodnotes', 'Move from Goodnotes, step by step'],
    ['/privacy', 'Privacy'],
] as const

for (const [path, heading] of pages) {
    test(`${path} is whole without a script, and the script takes it over`, async ({
        browser,
        page,
    }) => {
        const still = await browser.newContext({ javaScriptEnabled: false })
        const before = await still.newPage()
        await before.goto(path)
        await expect(before.getByRole('heading', { level: 1 })).toContainText(
            heading
        )
        const words = await before.locator('main').innerText()
        await still.close()

        const problems: string[] = []
        page.on('pageerror', error => problems.push(error.message))
        page.on(
            'console',
            said => said.type() === 'error' && problems.push(said.text())
        )
        await page.goto(path)
        await page.waitForLoadState('networkidle')
        expect(await page.locator('main').innerText()).toContain(
            words.slice(0, 500)
        )
        expect(problems).toEqual([])
    })
}

test('a choice shows its picture', async ({ page }) => {
    await page.goto('/')
    await page.getByText('Double tap').click()
    await expect(page.getByAltText('Settings for double tap')).toBeVisible()
    await expect(page.getByAltText('Settings for scribble')).toBeHidden()
})

test('a page that isn’t there says so', async ({ page }) => {
    const answer = await page.goto('/nothing-here')
    expect(answer!.status()).toBe(404)
    await expect(
        page.getByRole('heading', { name: 'There’s no page here' })
    ).toBeVisible()
    await page.getByRole('link', { name: 'Go to the homepage' }).click()
    await expect(page.getByRole('heading', { level: 1 })).toContainText(
        'The notebook'
    )
})
