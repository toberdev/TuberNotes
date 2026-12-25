import { createFileRoute, redirect } from '@tanstack/react-router'
import { z } from 'zod'

import { signIn, siteQuery } from '@/lib/api.ts'
import { email, password, useServerForm } from '@/lib/form.ts'
import { useSession } from '@/lib/session.ts'

import { Door, DoorLink } from '@/components/Door.tsx'
import { Button } from '@/components/ui/Button.tsx'
import { Field } from '@/components/ui/Field.tsx'
import { Form, FormProblem } from '@/components/ui/Form.tsx'

/** What just happened, for whoever it sent here. */
const news = {
    password:
        'Password changed. Sign in with the new one, here and on your iPads.',
    deleted: 'Account deleted.',
}

const SignIn = () => {
    const { after } = Route.useSearch()
    const session = useSession()
    const form = useServerForm(
        z.object({ email, password }),
        { email: '', password: '' },
        async values => {
            await signIn(values)
            await session.begun()
        }
    )

    return (
        <Door
            title='Sign in'
            below={
                <>
                    <DoorLink to='/forgot'>Forgot your password?</DoorLink>
                    <p>A new account needs an invitation for now.</p>
                </>
            }
        >
            {after && (
                <p role='status' className='text-[15px] text-pretty text-soft'>
                    {news[after]}
                </p>
            )}
            <Form of={form} className='flex flex-col gap-4'>
                <Field
                    name='email'
                    label='Email'
                    type='email'
                    autoComplete='username'
                />
                <Field
                    name='password'
                    label='Password'
                    type='password'
                    autoComplete='current-password'
                />
                <FormProblem form={form.form} />
                <Button
                    type='submit'
                    look='main'
                    size='large'
                    busy={form.form.formState.isSubmitting}
                >
                    Sign in
                </Button>
            </Form>
        </Door>
    )
}

export const Route = createFileRoute('/sign-in')({
    head: () => ({ meta: [{ title: 'Sign in · TuberNotes' }] }),
    validateSearch: z.object({
        after: z.enum(['password', 'deleted']).optional().catch(undefined),
    }),
    beforeLoad: async ({ context }) => {
        const site = await context.queryClient.ensureQueryData(siteQuery)
        if (site.email) throw redirect({ to: '/account' })
    },
    component: SignIn,
})
