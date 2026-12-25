import { cn } from '@/lib/cn.ts'

/** An iPad with a page on it, small enough to stand for one in a list. */
export const TinyIpad = ({ className }: { className?: string }) => (
    <svg
        aria-hidden
        viewBox='0 0 56 40'
        className={cn('h-auto shrink-0 text-ink', className)}
    >
        <rect
            x='1'
            y='1'
            width='54'
            height='38'
            rx='6'
            className='fill-[#1c1e22] stroke-edge'
        />
        <rect x='4' y='4' width='48' height='32' rx='3.2' fill='#fff' />
        <rect x='9' y='9.5' width='21' height='5' rx='1.4' fill='#b5cfe6' />
        <g
            fill='none'
            stroke='#1c2024'
            strokeWidth='1.3'
            strokeLinecap='round'
            strokeLinejoin='round'
        >
            <path d='M10 13.2c1.6-3.4 2.6-2.8 2.2-.4-.2 1.4 1.8-2.8 2.8-1.6.6.8-.6 1.8.6 1.8 1.6 0 1.4-2.2 2.8-2 1 .2-.2 2 1.2 2 1.6 0 1.8-2.4 3-1.8.8.4 0 1.8 1.2 1.8 1.4 0 2-1 3.6-1.4' />
            <path d='M10 20c1-1.4 1.8-.6 2.6 0s1.600-1.200 2.600-.4 1.800.6 2.600 0 1.600-.4 2.400.2' />
            <path d='M10 25.500c1.200-.8 2 .6 3 .2s1.600-1 2.600-.2' />
            <path
                d='M34 29.500c3-12 6-12 7.500-6s2.500 5 5.500-3.500'
                stroke='#1d6fb8'
            />
        </g>
    </svg>
)
