import { useQueryClient } from '@tanstack/react-query'
import { useNavigate } from '@tanstack/react-router'

import { accountQuery, siteQuery } from './api.ts'

/** Where a page goes once the server has started a session, or ended it. */
export const useSession = () => {
    const queryClient = useQueryClient()
    const navigate = useNavigate()

    return {
        begun: async () => {
            await queryClient.fetchQuery({ ...siteQuery, staleTime: 0 })
            await navigate({ to: '/account' })
        },
        ended: async (after?: 'password' | 'deleted') => {
            queryClient.setQueryData(
                siteQuery.queryKey,
                site => site && { ...site, email: null }
            )
            await navigate({ to: '/sign-in', search: { after } })
            // Not before: the page being left would ask for it again.
            queryClient.removeQueries(accountQuery)
        },
    }
}
