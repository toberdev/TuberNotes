import { type ComponentProps, useId, useState } from 'react'
import { useFormContext } from 'react-hook-form'

import { cn } from '@/lib/cn.ts'

import { Icon } from '@/components/Icon.tsx'

type FieldProps = Omit<ComponentProps<'input'>, 'name'> & {
    name: string
    label: string
    /** What the field takes. The error takes its place. */
    hint?: string
}

/** One field of the form around it, by name, with its label and what is wrong with it. */
export const Field = ({
    name,
    label,
    hint,
    type,
    className,
    ...rest
}: FieldProps) => {
    const id = useId()
    const {
        register,
        formState: { errors },
    } = useFormContext()
    const [isShown, setIsShown] = useState(false)
    const isPassword = type === 'password'
    const error = errors[name]?.message as string | undefined
    const note = error ?? hint

    return (
        <div className='flex flex-col gap-1.5'>
            <label htmlFor={id} className='text-[15px] font-medium'>
                {label}
            </label>
            <div className='relative'>
                <input
                    id={id}
                    type={isPassword && isShown ? 'text' : type}
                    aria-invalid={error ? true : undefined}
                    aria-describedby={note ? `${id}-note` : undefined}
                    // 16 px, or an iPad zooms the page in when the field is tapped.
                    className={cn(
                        'h-11 w-full rounded-control bg-card px-3.5 text-base shadow-card outline-none placeholder:text-faint',
                        'transition-shadow duration-150 ease-out focus-visible:shadow-focus aria-invalid:shadow-bad',
                        isPassword && 'pr-12',
                        className
                    )}
                    {...rest}
                    {...register(name)}
                />
                {isPassword && (
                    <button
                        type='button'
                        aria-label='Show password'
                        aria-pressed={isShown}
                        onClick={() => setIsShown(!isShown)}
                        className='absolute inset-y-0 right-0 grid w-11 place-items-center rounded-control text-quiet hover:text-ink'
                    >
                        <Icon
                            name={isShown ? 'eyeOff' : 'eye'}
                            className='size-5'
                        />
                    </button>
                )}
            </div>
            {note && (
                <p
                    // A new one comes in, rather than the old one's words changing.
                    key={note}
                    id={`${id}-note`}
                    role={error ? 'alert' : undefined}
                    className={cn(
                        'text-sm text-pretty',
                        error
                            ? 'animate-in text-danger duration-200 fade-in slide-in-from-top-1'
                            : 'text-quiet'
                    )}
                >
                    {note}
                </p>
            )}
        </div>
    )
}
