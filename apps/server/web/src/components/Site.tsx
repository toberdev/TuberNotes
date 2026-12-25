import { useQuery } from '@tanstack/react-query'
import { Link } from '@tanstack/react-router'
import type { ReactNode } from 'react'

import { siteQuery } from '@/lib/api.ts'
import { cn } from '@/lib/cn.ts'

import { Potato } from './Potato.tsx'

/** The public pages' header and footer. `show` is for a page that shows the app off. */
export const SiteFrame = ({
    show = false,
    children,
}: {
    show?: boolean
    children: ReactNode
}) => {
    const { data: site } = useQuery(siteQuery)

    return (
        <div className={cn('site', show && 'show')}>
            <header className='band'>
                <Link className='home' to='/'>
                    <Potato size={46} />
                    TuberNotes
                </Link>
                <nav aria-label='Main'>
                    <Link className='roomy' to='/' hash='features'>
                        Features
                    </Link>
                    <Link className='roomy' to='/' hash='pencil'>
                        Apple Pencil
                    </Link>
                    <Link className='roomy' to='/' hash='ask'>
                        Ask
                    </Link>
                    <Link className='roomy' to='/move-from-goodnotes'>
                        Move from Goodnotes
                    </Link>
                    {site?.email ? (
                        <Link to='/account'>Account</Link>
                    ) : (
                        <Link to='/sign-in'>Sign in</Link>
                    )}
                </nav>
            </header>
            <main>{children}</main>
            <footer className='band'>
                <nav aria-label='Footer'>
                    <Link to='/move-from-goodnotes'>Move from Goodnotes</Link>
                    <Link to='/privacy'>Privacy</Link>
                </nav>
                <p>
                    TuberNotes isn’t made by or connected with Goodnotes or
                    Apple. Goodnotes, iPad and Apple Pencil are their owners’
                    trademarks.
                </p>
            </footer>
        </div>
    )
}

/** A screenshot with a heading and a line under it. A row holds a big one and a small one. */
export const Feature = ({
    size,
    picture,
    alt,
    title,
    text,
}: {
    size: 'big' | 'small'
    picture: string
    alt: string
    title: string
    text: string
}) => (
    <li className={size}>
        <img src={`/static/shots/${picture}.webp`} alt={alt} loading='lazy' />
        <h3>{title}</h3>
        <p>{text}</p>
    </li>
)

/** One of a set, of which one is always picked. The stylesheet shows the picture in the same place in line. */
export const Choice = ({
    set,
    title,
    text,
    picked = false,
}: {
    set: string
    title: string
    text?: string
    picked?: boolean
}) => (
    <label>
        <input type='radio' name={set} defaultChecked={picked} />
        <span>{title}</span>
        {text && <small>{text}</small>}
    </label>
)

/** Where the app can be had, or that it can't be yet. */
export const Get = () => {
    const { data: site } = useQuery(siteQuery)
    if (site?.app_store) {
        return (
            <a className='button' href={site.app_store}>
                Get it free
            </a>
        )
    }

    return <p className='soon'>Not on the App Store yet</p>
}
