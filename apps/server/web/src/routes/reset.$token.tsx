import { createFileRoute } from '@tanstack/react-router'
import { z } from 'zod'

import { resetPassword } from '@/lib/api.ts'
import { newPassword, useServerForm } from '@/lib/form.ts'
import { useSession } from '@/lib/session.ts'

import { Door, DoorLink } from '@/components/Door.tsx'
import { Button } from '@/components/ui/Button.tsx'
import { Field } from '@/components/ui/Field.tsx'
import { Form, FormProblem } from '@/components/ui/Form.tsx'

const Reset = () => {
    const { token } = Route.useParams()
    const session = useSession()
    const form = useServerForm(
        z.object({ password: newPassword }),
        { password: '' },
        async values => {
            await resetPassword(token, values)
            await session.ended('password')
        }
    )

    return (
        <Door
            title='New password'
            below={<DoorLink to='/forgot'>Get another link</DoorLink>}
        >
            <Form of={form} className='flex flex-col gap-4'>
                <Field
                    name='password'
                    label='Password'
                    type='password'
                    autoComplete='new-password'
                    hint='At least 10 characters. Your iPads will have to sign in again.'
                />
                <FormProblem form={form.form} />
                <Button
                    type='submit'
                    look='main'
                    size='large'
                    busy={form.form.formState.isSubmitting}
                >
                    Save
                </Button>
            </Form>
        </Door>
    )
}

export const Route = createFileRoute('/reset/$token')({
    head: () => ({ meta: [{ title: 'New password · TuberNotes' }] }),
    component: Reset,
})
