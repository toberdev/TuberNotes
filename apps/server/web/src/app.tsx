import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import {
    type RouterHistory,
    RouterProvider,
    createRouter,
} from '@tanstack/react-router'

import { Refused } from '@/lib/api.ts'

import { routeTree } from './routeTree.gen.ts'

export const makeRouter = (history?: RouterHistory) => {
    const queryClient = new QueryClient({
        defaultOptions: {
            queries: {
                staleTime: 30_000,
                // An answer that is a no stays one.
                retry: (count, error) =>
                    !(error instanceof Refused) && count < 2,
            },
        },
    })

    return createRouter({
        routeTree,
        history,
        context: { queryClient },
        defaultPreload: 'intent',
        // The server has none of the browser's memory of where a page was.
        scrollRestoration: typeof window !== 'undefined',
    })
}

type Router = ReturnType<typeof makeRouter>

export const App = ({ router }: { router: Router }) => (
    <QueryClientProvider client={router.options.context.queryClient}>
        <RouterProvider router={router} />
    </QueryClientProvider>
)

declare module '@tanstack/react-router' {
    interface Register {
        router: Router
    }
}
