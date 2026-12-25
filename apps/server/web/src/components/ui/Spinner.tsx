import { cn } from '@/lib/cn.ts'

export const Spinner = ({ className }: { className?: string }) => (
    <svg
        aria-hidden
        viewBox='0 0 16 16'
        className={cn('size-4 animate-spin', className)}
    >
        <circle
            cx='8'
            cy='8'
            r='6.5'
            fill='none'
            stroke='currentColor'
            strokeWidth='2'
            strokeLinecap='round'
            pathLength='100'
            strokeDasharray='70 30'
        />
    </svg>
)
