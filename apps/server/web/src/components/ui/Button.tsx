import { type VariantProps, cva } from 'class-variance-authority'
import type { ComponentProps } from 'react'

import { cn } from '@/lib/cn.ts'

import { Spinner } from './Spinner.tsx'

const looks = cva(
    [
        'relative inline-flex shrink-0 items-center justify-center gap-2 rounded-control text-[15px] font-medium whitespace-nowrap select-none',
        'transition-[background-color,color,scale] duration-150 ease-out motion-safe:active:scale-[0.97]',
        'aria-disabled:cursor-default aria-disabled:active:scale-100',
    ],
    {
        variants: {
            look: {
                /** Ink, and one to a screen. */
                main: 'bg-ink text-on-ink hover:bg-ink/88',
                plain: 'bg-card text-ink shadow-card hover:bg-ground',
                quiet: 'text-soft hover:bg-hover hover:text-ink',
                /** Opens the question. */
                danger: 'text-danger hover:bg-danger/10',
                /** Answers it. */
                delete: 'bg-danger-solid text-white hover:bg-danger-solid/90',
            },
            size: {
                /** Under a finger it is 44, wherever it is. */
                small: 'h-9 px-3.5 pointer-coarse:h-11',
                large: 'h-11 px-5',
            },
        },
        defaultVariants: { look: 'plain', size: 'small' },
    }
)

type ButtonProps = ComponentProps<'button'> &
    VariantProps<typeof looks> & {
        /** Keeps the button's place and its focus, and takes no more clicks. */
        busy?: boolean
    }

export const Button = ({
    look,
    size,
    busy = false,
    className,
    children,
    onClick,
    type = 'button',
    ...rest
}: ButtonProps) => (
    <button
        type={type}
        aria-busy={busy || undefined}
        aria-disabled={busy || undefined}
        className={cn(looks({ look, size }), className)}
        onClick={event => (busy ? event.preventDefault() : onClick?.(event))}
        {...rest}
    >
        <span className={cn('contents', busy && 'invisible')}>{children}</span>
        {busy && <Spinner className='absolute' />}
    </button>
)
