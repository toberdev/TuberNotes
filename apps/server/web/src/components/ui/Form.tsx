import type { ReactNode } from 'react'
import {
    type FieldValues,
    FormProvider,
    type UseFormReturn,
} from 'react-hook-form'

/** A form from `useServerForm`, with its fields inside. */
export const Form = <Values extends FieldValues>({
    of: { form, submit },
    className,
    children,
}: {
    of: { form: UseFormReturn<Values>; submit: () => Promise<void> }
    className?: string
    children: ReactNode
}) => (
    <FormProvider {...form}>
        <form
            noValidate
            className={className}
            onSubmit={event => {
                event.preventDefault()
                void submit()
            }}
        >
            {children}
        </form>
    </FormProvider>
)

/** What the server said no to, when it wasn't about a field. */
export const FormProblem = ({
    form,
}: {
    form: { formState: { errors: { root?: Record<string, unknown> } } }
}) => {
    const problem = form.formState.errors.root?.server as
        { message?: string } | undefined

    return (
        problem?.message && (
            <p
                role='alert'
                className='animate-in text-sm text-pretty text-danger duration-200 fade-in slide-in-from-top-1'
            >
                {problem.message}
            </p>
        )
    )
}
