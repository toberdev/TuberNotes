import { useSuspenseQuery } from '@tanstack/react-query'
import { createFileRoute } from '@tanstack/react-router'
import { useState } from 'react'
import { z } from 'zod'

import { accountQuery, changePassword, deleteAccount } from '@/lib/api.ts'
import { newPassword, password, useServerForm } from '@/lib/form.ts'
import { useSession } from '@/lib/session.ts'

import { PageTitle } from '@/components/PageTitle.tsx'
import { Button } from '@/components/ui/Button.tsx'
import { Dialog, DialogButtons } from '@/components/ui/Dialog.tsx'
import { Field } from '@/components/ui/Field.tsx'
import { Form, FormProblem } from '@/components/ui/Form.tsx'
import { Row, Rows, Tray } from '@/components/ui/Tray.tsx'

const ChangePassword = () => {
    const session = useSession()
    const form = useServerForm(
        z.object({
            current: z.string().min(1, 'Enter your current password'),
            password: newPassword,
        }),
        { current: '', password: '' },
        async values => {
            await changePassword(values)
            await session.ended('password')
        }
    )

    return (
        <Form of={form} className='mt-5 flex flex-col gap-4'>
            <Field
                name='current'
                label='Current password'
                type='password'
                autoComplete='current-password'
            />
            <Field
                name='password'
                label='New password'
                type='password'
                autoComplete='new-password'
                hint='At least 10 characters'
            />
            <FormProblem form={form.form} />
            <DialogButtons>
                <Button
                    type='submit'
                    look='main'
                    size='large'
                    busy={form.form.formState.isSubmitting}
                >
                    Change password
                </Button>
            </DialogButtons>
        </Form>
    )
}

const DeleteAccount = () => {
    const session = useSession()
    const form = useServerForm(
        z.object({ password }),
        { password: '' },
        async values => {
            await deleteAccount(values)
            await session.ended('deleted')
        }
    )

    return (
        <Form of={form} className='mt-5 flex flex-col gap-4'>
            <Field
                name='password'
                label='Password'
                type='password'
                autoComplete='current-password'
            />
            <FormProblem form={form.form} />
            <DialogButtons>
                <Button
                    type='submit'
                    look='delete'
                    size='large'
                    busy={form.form.formState.isSubmitting}
                >
                    Delete account
                </Button>
            </DialogButtons>
        </Form>
    )
}

const Settings = () => {
    const { data: account } = useSuspenseQuery(accountQuery)
    const [asking, setAsking] = useState<'password' | 'delete'>()
    const close = () => setAsking(undefined)

    return (
        <>
            <PageTitle>Account</PageTitle>
            <div className='flex flex-col gap-6'>
                <Tray>
                    <Rows>
                        <Row className='pr-4'>
                            <span className='shrink-0'>Email</span>
                            <span className='truncate text-quiet'>
                                {account.email}
                            </span>
                        </Row>
                        <Row>
                            Password
                            <Button
                                look='quiet'
                                onClick={() => setAsking('password')}
                            >
                                Change
                            </Button>
                        </Row>
                    </Rows>
                </Tray>
                <Tray>
                    <Rows>
                        <Row>
                            Delete account
                            <Button
                                look='danger'
                                onClick={() => setAsking('delete')}
                            >
                                Delete
                            </Button>
                        </Row>
                    </Rows>
                </Tray>
            </div>
            <Dialog
                open={asking === 'password'}
                onClose={close}
                title='Change password'
                text='You and your iPads will have to sign in again.'
            >
                <ChangePassword />
            </Dialog>
            <Dialog
                open={asking === 'delete'}
                onClose={close}
                title='Delete your account?'
                text='All your iPads stop syncing. Their notebooks stay on them. This can’t be undone.'
            >
                <DeleteAccount />
            </Dialog>
        </>
    )
}

export const Route = createFileRoute('/account/settings')({
    component: Settings,
})
