import { useMutation } from '@tanstack/react-query'
import {
    Link,
    type LinkProps,
    Outlet,
    createFileRoute,
    redirect,
} from '@tanstack/react-router'

import { Refused, accountQuery, signOut, siteQuery } from '@/lib/api.ts'
import { useSession } from '@/lib/session.ts'

import { Icon, type IconName } from '@/components/Icon.tsx'
import { Potato } from '@/components/Potato.tsx'
import { Button } from '@/components/ui/Button.tsx'

const Place = ({
    icon,
    children,
    ...link
}: LinkProps & { icon: IconName; children: string }) => (
    <Link
        {...link}
        activeOptions={{ exact: true }}
        className='flex min-h-11 flex-1 items-center justify-center gap-2.5 rounded-full px-4 text-[15px] transition-colors duration-150 md:flex-none md:justify-start md:text-base'
        activeProps={{
            className: 'bg-card shadow-rest md:bg-picked md:shadow-none',
        }}
        inactiveProps={{ className: 'hover:bg-hover' }}
    >
        <Icon name={icon} />
        {children}
    </Link>
)

/** The iPad app's Settings, on the web: places down the side, trays beside them. */
const AccountFrame = () => {
    const session = useSession()
    const leave = useMutation({
        mutationFn: signOut,
        onSuccess: () => session.ended(),
    })
    const out = (
        <Button
            look='quiet'
            busy={leave.isPending}
            onClick={() => leave.mutate()}
        >
            {leave.isError ? 'Try signing out again' : 'Sign out'}
        </Button>
    )

    return (
        <div className='min-h-dvh md:grid md:grid-cols-[18rem_minmax(0,1fr)]'>
            <aside className='flex flex-col gap-3 p-3 md:sticky md:top-0 md:m-2 md:mr-0 md:h-[calc(100dvh-1rem)] md:rounded-pane md:shadow-pane'>
                <div className='flex items-center justify-between'>
                    <Link
                        to='/'
                        className='flex min-h-11 items-center gap-1.5 rounded-control px-1.5 text-lg font-medium tracking-tight'
                    >
                        <Potato size={40} />
                        TuberNotes
                    </Link>
                    <div className='md:hidden'>{out}</div>
                </div>
                <nav
                    aria-label='Account'
                    className='flex gap-1 rounded-full bg-tray p-1 shadow-tray md:flex-col md:bg-transparent md:p-0 md:shadow-none'
                >
                    <Place to='/account' icon='ipad'>
                        iPads
                    </Place>
                    <Place to='/account/settings' icon='person'>
                        Account
                    </Place>
                </nav>
                <div className='mt-auto hidden md:block'>{out}</div>
            </aside>
            <main className='mx-auto w-full max-w-176 px-3 pt-5 pb-16 md:px-10 md:pt-16'>
                <Outlet />
            </main>
        </div>
    )
}

export const Route = createFileRoute('/account')({
    head: () => ({ meta: [{ title: 'Account · TuberNotes' }] }),
    beforeLoad: async ({ context }) => {
        const site = await context.queryClient.ensureQueryData(siteQuery)
        if (!site.email) throw redirect({ to: '/sign-in' })
    },
    loader: async ({ context }) => {
        try {
            await context.queryClient.ensureQueryData(accountQuery)
        } catch (error) {
            if (!(error instanceof Refused && error.status === 401)) throw error
            // Signed out somewhere else since the page was opened.
            await context.queryClient.resetQueries(siteQuery)
            throw redirect({ to: '/sign-in' })
        }
    },
    component: AccountFrame,
})
