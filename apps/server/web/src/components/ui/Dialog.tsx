import { Dialog as Base } from '@base-ui/react/dialog'
import type { ReactNode } from 'react'

import { Button } from './Button.tsx'

/** A question over the page. Its own buttons go in it, beside `DialogCancel`. */
export const Dialog = ({
    open,
    onClose,
    title,
    text,
    children,
}: {
    open: boolean
    onClose: () => void
    title: string
    text?: string
    children: ReactNode
}) => (
    <Base.Root open={open} onOpenChange={isOpen => !isOpen && onClose()}>
        <Base.Portal>
            <Base.Backdrop className='fixed inset-0 bg-[#0b0f1a]/25 transition-opacity duration-200 data-ending-style:opacity-0 data-starting-style:opacity-0 dark:bg-black/50' />
            <Base.Popup className='fixed top-1/2 left-1/2 max-h-[calc(100dvh-2rem)] w-[calc(100vw-2rem)] max-w-105 -translate-1/2 overflow-y-auto rounded-pane bg-card/90 p-5 shadow-dialog backdrop-blur-2xl transition-[opacity,scale] duration-200 ease-out outline-none data-ending-style:scale-96 data-ending-style:opacity-0 data-starting-style:scale-96 data-starting-style:opacity-0 motion-reduce:transition-opacity'>
                <Base.Title className='text-lg leading-6 font-medium wrap-anywhere'>
                    {title}
                </Base.Title>
                {text && (
                    <Base.Description className='mt-1.5 text-[15px] text-pretty text-soft'>
                        {text}
                    </Base.Description>
                )}
                {children}
            </Base.Popup>
        </Base.Portal>
    </Base.Root>
)

export const DialogButtons = ({ children }: { children: ReactNode }) => (
    <div className='mt-1 flex justify-end gap-2'>
        <Base.Close render={<Button look='quiet' size='large' />}>
            Cancel
        </Base.Close>
        {children}
    </div>
)
