import { createFileRoute } from '@tanstack/react-router'
import { z } from 'zod'

import { sendReset } from '@/lib/api.ts'
import { email, useServerForm } from '@/lib/form.ts'

import { Door, DoorLink } from '@/components/Door.tsx'
import { Button } from '@/components/ui/Button.tsx'
import { Field } from '@/components/ui/Field.tsx'
import { Form, FormProblem } from '@/components/ui/Form.tsx'

const Forgot = () => {
    const form = useServerForm(z.object({ email }), { email: '' }, sendReset)
    const below = <DoorLink to='/sign-in'>Back to sign in</DoorLink>

    if (form.form.formState.isSubmitSuccessful) {
        return (
            <Door title='Check your email' below={below}>
                <p role='status' className='text-[15px] text-pretty text-soft'>
                    If {form.form.getValues('email')} has an account, a link is
                    on its way. It works for 30 minutes.
                </p>
            </Door>
        )
    }

    return (
        <Door title='New password' below={below}>
            <Form of={form} className='flex flex-col gap-4'>
                <Field
                    name='email'
                    label='Email'
                    type='email'
                    autoComplete='username'
                />
                <FormProblem form={form.form} />
                <Button
                    type='submit'
                    look='main'
                    size='large'
                    busy={form.form.formState.isSubmitting}
                >
                    Send a link
                </Button>
            </Form>
        </Door>
    )
}

export const Route = createFileRoute('/forgot')({
    head: () => ({ meta: [{ title: 'New password · TuberNotes' }] }),
    component: Forgot,
})
