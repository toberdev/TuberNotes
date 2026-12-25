import {
    useMutation,
    useQueryClient,
    useSuspenseQuery,
} from '@tanstack/react-query'
import { createFileRoute } from '@tanstack/react-router'
import { useState } from 'react'

import { type Device, accountQuery, removeDevice } from '@/lib/api.ts'
import { cn } from '@/lib/cn.ts'

import { Icon } from '@/components/Icon.tsx'
import { PageTitle } from '@/components/PageTitle.tsx'
import { TinyIpad } from '@/components/TinyIpad.tsx'
import { Button } from '@/components/ui/Button.tsx'
import { Dialog, DialogButtons } from '@/components/ui/Dialog.tsx'
import { Card, Row, Rows, Tray, TrayTitle } from '@/components/ui/Tray.tsx'

const ago = new Intl.RelativeTimeFormat('en', { numeric: 'auto' })
const units = [
    ['week', 604_800],
    ['day', 86_400],
    ['hour', 3600],
    ['minute', 60],
] as const

/** An iPad says it is open every minute or so, so a few of them missed is closed. */
const isOpen = ({ since }: Device) => since < 180

const lastOpen = ({ since }: Device) => {
    const [unit, seconds] = units.find(([, length]) => since >= length)!

    return `Last open ${ago.format(-Math.floor(since / seconds), unit)}`
}

/** In the app's own words. */
const way = ['Settings', 'Backup & sync', 'TuberNotes', 'Sign in']

const Way = ({ className }: { className?: string }) => (
    <ol
        className={cn(
            'flex flex-wrap items-center gap-x-1 gap-y-1.5 text-[15px] font-medium',
            className
        )}
    >
        {way.map((place, index) => (
            <li key={place} className='flex items-center gap-1'>
                <span className='rounded-lg bg-hover px-2.5 py-1'>{place}</span>
                {index < way.length - 1 && (
                    <Icon name='chevron' className='size-4 text-quiet' />
                )}
            </li>
        ))}
    </ol>
)

const RemoveIpad = ({
    device,
    onClose,
}: {
    device: Device | undefined
    onClose: () => void
}) => {
    const queryClient = useQueryClient()
    // Keeps its name on the way out.
    const [shown, setShown] = useState(device)
    if (device && device !== shown) setShown(device)
    const remove = useMutation({
        mutationFn: (key: string) => removeDevice(key),
        onSuccess: async () => {
            await queryClient.invalidateQueries(accountQuery)
            close()
        },
    })
    const close = () => {
        remove.reset()
        onClose()
    }

    return (
        <Dialog
            open={!!device}
            onClose={close}
            title={`Remove ${shown?.name}?`}
            text='It’s signed out and stops syncing. Notebooks already on it stay there.'
        >
            <div className='mt-5 flex flex-col gap-3'>
                {remove.error && (
                    <p role='alert' className='text-sm text-danger'>
                        Couldn’t remove it. Try again in a minute.
                    </p>
                )}
                <DialogButtons>
                    <Button
                        look='delete'
                        size='large'
                        busy={remove.isPending}
                        onClick={() => shown && remove.mutate(shown.key)}
                    >
                        Remove
                    </Button>
                </DialogButtons>
            </div>
        </Dialog>
    )
}

const Ipads = () => {
    const { data: account } = useSuspenseQuery(accountQuery)
    const [removing, setRemoving] = useState<Device>()

    return (
        <>
            <PageTitle>iPads</PageTitle>
            {account.devices.length === 0 ? (
                <div className='flex flex-col items-center gap-3 px-4 py-14 text-center'>
                    <TinyIpad className='w-40 -rotate-4' />
                    <h2 className='mt-3 text-xl font-medium'>No iPads yet</h2>
                    <p className='text-[15px] text-soft'>
                        In TuberNotes on your iPad, go to:
                    </p>
                    <Way className='justify-center' />
                </div>
            ) : (
                <div className='flex flex-col gap-6'>
                    {account.waiting && (
                        <p className='flex items-center gap-3 px-1 text-[15px] text-pretty text-soft'>
                            <Icon name='clock' />
                            Some changes are only on an iPad that isn’t open.
                            Open TuberNotes on it.
                        </p>
                    )}
                    <Tray>
                        <TrayTitle
                            aside={`${account.devices.length} of ${account.most}`}
                        >
                            Syncing
                        </TrayTitle>
                        <Rows>
                            {account.devices.map(device => (
                                <Row
                                    key={device.key}
                                    className='min-h-18 gap-3.5'
                                >
                                    <TinyIpad className='w-14' />
                                    <div className='min-w-0 flex-1'>
                                        <p className='truncate text-base font-medium'>
                                            {device.name}
                                        </p>
                                        <p className='flex items-center gap-1.5 text-sm text-quiet'>
                                            {isOpen(device) ? (
                                                <>
                                                    <span className='size-2 rounded-full bg-success' />
                                                    Open now
                                                </>
                                            ) : (
                                                lastOpen(device)
                                            )}
                                        </p>
                                    </div>
                                    <Button
                                        look='quiet'
                                        aria-label={`Remove ${device.name}`}
                                        onClick={() => setRemoving(device)}
                                    >
                                        Remove
                                    </Button>
                                </Row>
                            ))}
                        </Rows>
                    </Tray>
                    {account.devices.length < account.most && (
                        <Tray>
                            <TrayTitle>Add an iPad</TrayTitle>
                            <Card className='p-4'>
                                <Way />
                            </Card>
                        </Tray>
                    )}
                </div>
            )}
            <RemoveIpad
                device={removing}
                onClose={() => setRemoving(undefined)}
            />
        </>
    )
}

export const Route = createFileRoute('/account/')({
    head: () => ({ meta: [{ title: 'iPads · TuberNotes' }] }),
    component: Ipads,
})
