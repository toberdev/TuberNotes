import { Link, type LinkProps } from '@tanstack/react-router'
import type { ReactNode } from 'react'

import { Potato } from './Potato.tsx'
import { Card, Tray, TrayTitle } from './ui/Tray.tsx'

/** Every page there is before the account: one card on a sheet of dotted paper. */
export const Door = ({
    title,
    below,
    children,
}: {
    title: string
    /** Where else to go, under the card. */
    below?: ReactNode
    children: ReactNode
}) => (
    <main className='relative isolate flex min-h-dvh justify-center px-4 pt-[max(2.5rem,12vh)] pb-10'>
        <div aria-hidden className='absolute inset-0 -z-10 paper' />
        <div className='flex w-full max-w-100 flex-col gap-5'>
            <Link
                to='/'
                className='group flex min-h-11 items-center gap-2 self-start rounded-control text-[22px] font-medium tracking-tight'
            >
                <span className='transition-transform duration-300 ease-out group-hover:-rotate-8'>
                    <Potato size={52} />
                </span>
                TuberNotes
            </Link>
            <Tray className='animate-in shadow-pane duration-300 ease-out fade-in slide-in-from-bottom-2 motion-reduce:animate-none'>
                <TrayTitle as='h1'>{title}</TrayTitle>
                <Card className='flex flex-col gap-4 p-4'>{children}</Card>
            </Tray>
            {below && (
                <div className='flex flex-col items-start px-5 text-[15px] text-quiet'>
                    {below}
                </div>
            )}
        </div>
    </main>
)

export const DoorLink = (props: LinkProps & { children: ReactNode }) => (
    <Link
        {...props}
        className='inline-flex min-h-11 items-center text-accent underline-offset-4 hover:underline'
    />
)
