import { queryOptions } from '@tanstack/react-query'

/** The server understood and said no. `field` is the one on the form it is about. */
export class Refused extends Error {
    constructor(
        readonly status: number,
        readonly field: string | undefined,
        message: string
    ) {
        super(message)
    }
}

const ask = async <T = void>(
    method: string,
    path: string,
    body?: unknown
): Promise<T> => {
    const answer = await fetch(`/api/site${path}`, {
        method,
        headers: {
            accept: 'application/json',
            ...(body !== undefined && { 'content-type': 'application/json' }),
        },
        body: body === undefined ? undefined : JSON.stringify(body),
    })
    const text = await answer.text()
    if (answer.ok) return (text ? JSON.parse(text) : undefined) as T
    let said: { field?: string; message?: string } = {}
    try {
        said = JSON.parse(text)
    } catch {
        // A proxy's own page, when the server is down.
    }
    throw new Refused(
        answer.status,
        said.field,
        said.message ?? 'Something went wrong. Try again in a minute.'
    )
}

export interface Site {
    /** Whose session this is. */
    email: string | null
    app_store: string
    contact: string
}

export interface Device {
    key: string
    name: string
    /** Seconds since it last said it was open. */
    since: number
}

export interface Account {
    email: string
    devices: Device[]
    /** How many iPads an account can have. */
    most: number
    /** Whether changes wait for an iPad that isn't open. */
    waiting: boolean
}

export const siteQuery = queryOptions({
    queryKey: ['site'],
    queryFn: () => ask<Site>('GET', ''),
    staleTime: Infinity,
})

export const accountQuery = queryOptions({
    queryKey: ['account'],
    queryFn: () => ask<Account>('GET', '/account'),
    refetchInterval: 60_000,
})

export const signIn = (form: { email: string; password: string }) =>
    ask('POST', '/session', form)
export const signOut = () => ask('DELETE', '/session')
export const signUp = (form: {
    email: string
    password: string
    invite: string
}) => ask('POST', '/account', form)
export const removeDevice = (key: string) =>
    ask('DELETE', `/account/devices/${encodeURIComponent(key)}`)
export const changePassword = (form: { current: string; password: string }) =>
    ask('PUT', '/account/password', form)
export const deleteAccount = (form: { password: string }) =>
    ask('POST', '/account/delete', form)
export const sendReset = (form: { email: string }) =>
    ask('POST', '/forgot', form)
export const resetPassword = (token: string, form: { password: string }) =>
    ask('POST', `/reset/${encodeURIComponent(token)}`, form)
