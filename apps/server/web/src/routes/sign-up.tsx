import { Link, createFileRoute, redirect } from '@tanstack/react-router'
import { z } from 'zod'

import { signUp, siteQuery } from '@/lib/api.ts'
import { email, newPassword, useServerForm } from '@/lib/form.ts'
import { useSession } from '@/lib/session.ts'

import { Door, DoorLink } from '@/components/Door.tsx'
import { Button } from '@/components/ui/Button.tsx'
import { Field } from '@/components/ui/Field.tsx'
import { Form, FormProblem } from '@/components/ui/Form.tsx'

const SignUp = () => {
    const { invite } = Route.useSearch()
    const session = useSession()
    const form = useServerForm(
        z.object({
            email,
            password: newPassword,
            invite: z.string().trim().min(1, 'Enter your invitation'),
        }),
        { email: '', password: '', invite: invite ?? '' },
        async values => {
            await signUp(values)
            await session.begun()
        }
    )
    // The link brings it, so it's asked for only when there is something to fix.
    const asksInvite = !invite || !!form.form.formState.errors.invite

    return (
        <Door
            title='Create an account'
            below={<DoorLink to='/sign-in'>Sign in instead</DoorLink>}
        >
            <Form of={form} className='flex flex-col gap-4'>
                {asksInvite && (
                    <Field
                        name='invite'
                        label='Invitation'
                        autoComplete='off'
                        autoCapitalize='none'
                        spellCheck={false}
                    />
                )}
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
                    autoComplete='new-password'
                    hint='At least 10 characters'
                />
                <FormProblem form={form.form} />
                <Button
                    type='submit'
                    look='main'
                    size='large'
                    busy={form.form.formState.isSubmitting}
                >
                    Create account
                </Button>
                <p className='text-sm text-quiet'>
                    See{' '}
                    <Link
                        to='/privacy'
                        className='text-accent underline underline-offset-4'
                    >
                        what we keep
                    </Link>
                    .
                </p>
            </Form>
        </Door>
    )
}

export const Route = createFileRoute('/sign-up')({
    head: () => ({ meta: [{ title: 'Create an account · TuberNotes' }] }),
    // An invitation of digits alone reads as a number.
    validateSearch: z.object({
        invite: z.coerce.string().optional().catch(undefined),
    }),
    beforeLoad: async ({ context }) => {
        const site = await context.queryClient.ensureQueryData(siteQuery)
        if (site.email) throw redirect({ to: '/account' })
    },
    component: SignUp,
})
