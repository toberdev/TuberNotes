import type { QueryClient } from '@tanstack/react-query'
import {
    HeadContent,
    Outlet,
    createRootRouteWithContext,
    useRouter,
} from '@tanstack/react-router'

import { Door, DoorLink } from '@/components/Door.tsx'
import { Button } from '@/components/ui/Button.tsx'

const Problem = () => {
    const router = useRouter()

    return (
        <Door title='Couldn’t load this page'>
            <p className='text-[15px] text-soft'>
                Check your connection and try again.
            </p>
            <Button
                look='main'
                size='large'
                onClick={() => void router.invalidate()}
            >
                Try again
            </Button>
        </Door>
    )
}

const Nowhere = () => (
    <Door title='There’s no page here'>
        <DoorLink to='/'>Go to the homepage</DoorLink>
    </Door>
)

export const Route = createRootRouteWithContext<{ queryClient: QueryClient }>()(
    {
        head: () => ({ meta: [{ title: 'TuberNotes' }] }),
        component: () => (
            <>
                <HeadContent />
                <Outlet />
            </>
        ),
        errorComponent: Problem,
        notFoundComponent: Nowhere,
    }
)
