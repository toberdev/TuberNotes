import type { ComponentProps, ReactNode } from 'react'

import { cn } from '@/lib/cn.ts'

/** Recessed, and holds a white card with 4 points around it. What describes the card goes in the tray. */
export const Tray = ({ className, ...rest }: ComponentProps<'section'>) => (
    <section
        className={cn(
            'flex flex-col gap-1 rounded-tray bg-tray p-1 shadow-tray',
            className
        )}
        {...rest}
    />
)

export const TrayTitle = ({
    as: Heading = 'h2',
    aside,
    children,
}: {
    as?: 'h1' | 'h2'
    aside?: ReactNode
    children: ReactNode
}) => (
    <div className='flex items-baseline justify-between gap-4 px-4 pt-2 pb-1 text-[15px]'>
        <Heading className='font-medium'>{children}</Heading>
        {aside && <span className='text-quiet tabular-nums'>{aside}</span>}
    </div>
)

export const Card = ({ className, ...rest }: ComponentProps<'div'>) => (
    <div
        className={cn('rounded-card bg-card shadow-rest', className)}
        {...rest}
    />
)

/** Rows in a card, with a hairline between them. */
export const Rows = ({ className, ...rest }: ComponentProps<'ul'>) => (
    <ul
        className={cn(
            'divide-y divide-hairline overflow-clip rounded-card bg-card shadow-rest',
            className
        )}
        {...rest}
    />
)

export const Row = ({ className, ...rest }: ComponentProps<'li'>) => (
    <li
        className={cn(
            'flex min-h-14 items-center justify-between gap-4 py-2 pr-2 pl-4 text-[15px]',
            className
        )}
        {...rest}
    />
)

export const TrayNote = ({ className, ...rest }: ComponentProps<'p'>) => (
    <p
        className={cn(
            'px-4 pt-1 pb-2 text-sm text-pretty text-quiet',
            className
        )}
        {...rest}
    />
)
