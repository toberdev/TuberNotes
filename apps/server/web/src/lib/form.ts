import { zodResolver } from '@hookform/resolvers/zod'
import {
    type DefaultValues,
    type FieldValues,
    type Path,
    useForm,
} from 'react-hook-form'
import { z } from 'zod'

import { Refused } from './api.ts'

export const email = z.email('Enter an email address')
export const password = z.string().min(1, 'Enter your password')
/** The server's own rule, in src/models/users.rs. */
export const newPassword = z.string().min(10, 'Use at least 10 characters')

/**
 * A form that puts the server's no beside the field it is about, or over the
 * button when it is about none of them.
 */
export const useServerForm = <Values extends FieldValues>(
    schema: z.ZodType<Values, Values>,
    defaultValues: DefaultValues<Values>,
    send: (values: Values) => Promise<unknown>
) => {
    const form = useForm<Values>({
        resolver: zodResolver(schema),
        defaultValues,
    })
    const submit = form.handleSubmit(async values => {
        try {
            await send(values)
        } catch (error) {
            const refused = error instanceof Refused ? error : undefined
            const field = refused?.field
            form.setError(
                field && field in values
                    ? (field as Path<Values>)
                    : 'root.server',
                {
                    message:
                        refused?.message ??
                        'Couldn’t reach TuberNotes. Check your connection and try again.',
                },
                { shouldFocus: true }
            )
        }
    })

    return { form, submit }
}
