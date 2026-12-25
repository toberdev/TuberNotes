import { type Page, expect, test } from '@playwright/test'
import { execFileSync } from 'node:child_process'

const PASSWORD = 'a long enough one'

const invitation = () => {
    const said = execFileSync('e2e/server', ['invite'], { encoding: 'utf8' })

    return /\/sign-up\?invite=\S+/.exec(said)![0]
}

const signUp = async (page: Page, email: string) => {
    await page.goto(invitation())
    await page.getByLabel('Email').fill(email)
    await page.getByLabel('Password', { exact: true }).fill(PASSWORD)
    await page.getByRole('button', { name: 'Create account' }).click()
    await expect(page.getByRole('heading', { level: 1 })).toBeVisible()
}

const signIn = async (page: Page, email: string, password: string) => {
    await page.getByLabel('Email').fill(email)
    await page.getByLabel('Password', { exact: true }).fill(password)
    await page.getByRole('button', { name: 'Sign in' }).click()
}

/** An iPad signs in, as the app does. */
const addIpad = async (page: Page, email: string, n: number, name: string) => {
    const answer = await page.request.post('/api/devices', {
        data: {
            email,
            password: PASSWORD,
            key: `0${n}`.repeat(32),
            name,
        },
    })
    expect(answer.status()).toBe(200)
}

// Anything the content security policy stops, or React trips over, is said here.
test.beforeEach(({ page }) => {
    page.on('pageerror', error => {
        throw error
    })
    page.on('console', message => {
        const isRefusal = /status of 4\d\d/.test(message.text())
        if (message.type() === 'error' && !isRefusal) {
            throw new Error(message.text())
        }
    })
})

test('an invitation makes an account, once', async ({ page }) => {
    const link = invitation()
    await page.goto(link)
    await expect(page.getByLabel('Invitation')).toBeHidden()
    await page.getByLabel('Email').fill('not an address')
    await page.getByLabel('Password', { exact: true }).fill('short')
    await page.getByRole('button', { name: 'Create account' }).click()
    await expect(page.getByText('Enter an email address')).toBeVisible()
    await expect(page.getByText('Use at least 10 characters')).toBeVisible()

    await page.getByLabel('Email').fill('ana@example.com')
    await page.getByLabel('Password', { exact: true }).fill(PASSWORD)
    await page.getByRole('button', { name: 'Create account' }).click()
    await expect(page.getByText('No iPads yet')).toBeVisible()

    await page.getByRole('button', { name: 'Sign out' }).click()
    await expect(page).toHaveURL('/sign-in')
    await page.goto(link)
    await page.getByLabel('Email').fill('ben@example.com')
    await page.getByLabel('Password', { exact: true }).fill(PASSWORD)
    await page.getByRole('button', { name: 'Create account' }).click()
    // The used one is shown, with what is wrong with it.
    await expect(page.getByLabel('Invitation')).toHaveAttribute(
        'aria-invalid',
        'true'
    )
})

test('the account needs a sign in, and signing in takes you there', async ({
    page,
}) => {
    await signUp(page, 'cam@example.com')
    await page.getByRole('button', { name: 'Sign out' }).click()
    await expect(page).toHaveURL('/sign-in')
    await page.goto('/account/settings')
    await expect(page).toHaveURL('/sign-in')

    await signIn(page, 'cam@example.com', 'a wrong one')
    await expect(page.getByRole('alert')).toHaveText(
        'That email address and password don’t match an account.'
    )
    await signIn(page, 'cam@example.com', PASSWORD)
    await expect(page).toHaveURL('/account')
    await page.goto('/sign-in')
    await expect(page).toHaveURL('/account')
    await page.goto('/')
    await page.getByRole('link', { name: 'Account' }).click()
    await expect(page).toHaveURL('/account')
})

test('an iPad can be removed', async ({ page }) => {
    await signUp(page, 'dee@example.com')
    await addIpad(page, 'dee@example.com', 1, 'Desk iPad')
    await addIpad(page, 'dee@example.com', 2, 'Old iPad')
    await page.reload()
    await expect(page.getByText('2 of 10')).toBeVisible()
    await expect(page.getByText('Open now')).toHaveCount(2)

    await page.getByRole('button', { name: 'Remove Old iPad' }).click()
    const question = page.getByRole('dialog', { name: 'Remove Old iPad?' })
    await question.getByRole('button', { name: 'Cancel' }).click()
    await expect(question).toBeHidden()
    await page.getByRole('button', { name: 'Remove Old iPad' }).click()
    await question.getByRole('button', { name: 'Remove' }).click()
    await expect(page.getByText('1 of 10')).toBeVisible()
    await expect(page.getByText('Old iPad', { exact: true })).toBeHidden()
})

test('a new password signs everything out', async ({ page }) => {
    await signUp(page, 'eli@example.com')
    await page.getByRole('link', { name: 'Account' }).click()
    await page.getByRole('button', { name: 'Change' }).click()
    const change = page.getByRole('dialog', { name: 'Change password' })
    await change.getByLabel('Current password').fill('a wrong one')
    await change.getByLabel('New password').fill('another long one')
    await change.getByRole('button', { name: 'Change password' }).click()
    await expect(change.getByRole('alert')).toHaveText(
        'That isn’t your current password.'
    )
    await change.getByLabel('Current password').fill(PASSWORD)
    await change.getByRole('button', { name: 'Change password' }).click()
    await expect(page.getByRole('status')).toContainText('Password changed.')
    await signIn(page, 'eli@example.com', 'another long one')
    await expect(page).toHaveURL('/account')
})

test('a deleted account is gone', async ({ page }) => {
    await signUp(page, 'fay@example.com')
    await page.getByRole('link', { name: 'Account' }).click()
    await page.getByRole('button', { name: 'Delete' }).click()
    const question = page.getByRole('dialog', { name: 'Delete your account?' })
    await question.getByLabel('Password', { exact: true }).fill(PASSWORD)
    await question.getByRole('button', { name: 'Delete account' }).click()
    await expect(page.getByRole('status')).toHaveText('Account deleted.')
    await signIn(page, 'fay@example.com', PASSWORD)
    await expect(page.getByRole('alert')).toBeVisible()
})

test('a forgotten password gets a link, and an old link says so', async ({
    page,
}) => {
    await page.goto('/sign-in')
    await page.getByRole('link', { name: 'Forgot your password?' }).click()
    await expect(page).toHaveTitle('New password · TuberNotes')
    await page.getByLabel('Email').fill('nobody@example.com')
    await page.getByRole('button', { name: 'Send a link' }).click()
    await expect(page.getByRole('status')).toContainText('nobody@example.com')

    await page.goto('/reset/abc')
    await page.getByLabel('Password', { exact: true }).fill(PASSWORD)
    await page.getByRole('button', { name: 'Save' }).click()
    await expect(page.getByRole('alert')).toContainText('Ask for another.')
})
