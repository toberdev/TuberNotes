import { cn } from '@/lib/cn.ts'

/*
 * The app's own icons, Marker: a fine even line, and a swipe of highlighter
 * over the part that does the work. Copied from the drawings in
 * apps/ipad/Tools/icons, on their grid of 24.
 */
const drawings = {
    ipad: {
        tint: 'M6.2 5.6H17.8A3 3 0 0 1 20.8 8.6V15.4A3 3 0 0 1 17.8 18.4H6.2A3 3 0 0 1 3.2 15.4V8.6A3 3 0 0 1 6.2 5.6Z',
        line: 'M6.2 5.6H17.8A3 3 0 0 1 20.8 8.6V15.4A3 3 0 0 1 17.8 18.4H6.2A3 3 0 0 1 3.2 15.4V8.6A3 3 0 0 1 6.2 5.6Z',
    },
    person: {
        tint: 'M4.6 19.8C5.1 15.8 8 14 12 14C16 14 18.9 15.8 19.4 19.8Z M8.2 7.8A3.8 3.8 0 1 1 15.8 7.8A3.8 3.8 0 1 1 8.2 7.8Z',
        line: 'M4.6 19.8C5.1 15.8 8 14 12 14C16 14 18.9 15.8 19.4 19.8Z M8.2 7.8A3.8 3.8 0 1 1 15.8 7.8A3.8 3.8 0 1 1 8.2 7.8Z',
    },
    lock: {
        tint: 'M7.8 10.4H16.2A3 3 0 0 1 19.2 13.4V17.4A3 3 0 0 1 16.2 20.4H7.8A3 3 0 0 1 4.8 17.4V13.4A3 3 0 0 1 7.8 10.4Z',
        line: 'M8 10.4V8A4 4 0 0 1 16 8V10.4 M7.8 10.4H16.2A3 3 0 0 1 19.2 13.4V17.4A3 3 0 0 1 16.2 20.4H7.8A3 3 0 0 1 4.8 17.4V13.4A3 3 0 0 1 7.8 10.4Z M12 14.2V16.6',
    },
    eye: {
        tint: 'M9 12A3 3 0 1 1 15 12A3 3 0 1 1 9 12Z',
        line: 'M2.9 12C4.9 8 8.1 5.8 12 5.8C15.9 5.8 19.1 8 21.1 12C19.1 16 15.9 18.2 12 18.2C8.1 18.2 4.9 16 2.9 12Z M9 12A3 3 0 1 1 15 12A3 3 0 1 1 9 12Z',
    },
    eyeOff: {
        tint: 'M2.9 12C4.9 8 8.1 5.8 12 5.8C15.9 5.8 19.1 8 21.1 12C19.1 16 15.9 18.2 12 18.2C8.1 18.2 4.9 16 2.9 12Z',
        line: 'M9.4 6.2A9.6 9.6 0 0 1 12 5.8C15.9 5.8 19.1 8 21.1 12A14.6 14.6 0 0 1 18.4 15.6 M15.2 17.6A9.4 9.4 0 0 1 12 18.2C8.1 18.2 4.9 16 2.9 12A14.4 14.4 0 0 1 6.4 7.8 M4.4 4L19.8 20',
    },
    warning: {
        tint: 'M10.41 5.38C11.4 3.66 12.6 3.66 13.59 5.38L20.61 17.62C21.6 19.34 20.98 20.4 19 20.4L5 20.4C3.02 20.4 2.4 19.34 3.39 17.62Z',
        line: 'M10.41 5.38C11.4 3.66 12.6 3.66 13.59 5.38L20.61 17.62C21.6 19.34 20.98 20.4 19 20.4L5 20.4C3.02 20.4 2.4 19.34 3.39 17.62Z M12 9.4V13.6',
        dot: 'M11 16.8A1 1 0 1 1 13 16.8A1 1 0 1 1 11 16.8Z',
    },
    chevron: { line: 'M9 5.4L15.6 12L9 18.6' },
    clock: {
        tint: 'M12 12V3.4A8.6 8.6 0 0 1 20.6 12Z',
        line: 'M3.4 12A8.6 8.6 0 1 1 20.6 12A8.6 8.6 0 1 1 3.4 12Z M12 7V12H16',
    },
} satisfies Record<string, { tint?: string; line: string; dot?: string }>

export type IconName = keyof typeof drawings

export const Icon = ({
    name,
    className,
}: {
    name: IconName
    className?: string
}) => {
    const { tint, line, dot }: { tint?: string; line: string; dot?: string } =
        drawings[name]

    return (
        <svg
            aria-hidden
            viewBox='0 0 24 24'
            className={cn('size-6 shrink-0', className)}
        >
            {tint && <path d={tint} className='fill-marker' />}
            <path
                d={line}
                fill='none'
                stroke='currentColor'
                strokeWidth={1.6}
                strokeLinecap='round'
                strokeLinejoin='round'
            />
            {dot && <path d={dot} fill='currentColor' />}
        </svg>
    )
}
