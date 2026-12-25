import { useQuery } from '@tanstack/react-query'
import { createFileRoute } from '@tanstack/react-router'

import { siteQuery } from '@/lib/api.ts'

import { SiteFrame } from '@/components/Site.tsx'

const Privacy = () => {
    const contact = useQuery(siteQuery).data?.contact

    return (
        <SiteFrame>
            <article>
                <h1>Privacy</h1>
                <p className='quiet'>Draft of December 25, 2026</p>

                <h2>The app without an account</h2>
                <p>
                    Your notebooks are on your iPad. TuberNotes has no ads, no
                    trackers and no analytics.
                </p>

                <h2>Backup to another service</h2>
                <p>
                    If you connect Google Drive, Dropbox, OneDrive, iCloud Drive
                    or a WebDAV server, the app sends your notebooks, their
                    pictures and recordings, and your settings straight to that
                    service. They don’t pass through us. You can encrypt a
                    backup with a passphrase.
                </p>
                <p>
                    In Google Drive, the app can see and change only the files
                    it made there. It uses them to back up, sync and restore
                    your notebooks, and for nothing else. We never receive them,
                    and neither does anyone else. Disconnect Google Drive in the
                    app’s settings to end its access.
                </p>

                <h2>The assistant</h2>
                <p>
                    If you turn on the assistant, what you ask and the pages you
                    ask about go from your iPad to the AI company you choose,
                    under that company’s terms. They don’t pass through us.
                </p>

                <h2>An account</h2>
                <p>An account is for syncing your iPads. We keep:</p>
                <ul>
                    <li>
                        your email address, and a scrambled form of your
                        password that can’t be turned back into it
                    </li>
                    <li>
                        each iPad’s name, its public key, its internet address
                        and when it was last connected
                    </li>
                    <li>
                        changes waiting for an iPad that was closed, for up to
                        14 days
                    </li>
                </ul>
                <p>
                    Changes are encrypted on your iPad with a key we don’t have.
                    We can see how many there are, their size and when they were
                    sent. We can’t read them.
                </p>
                <p>
                    When two iPads can’t connect directly, what they send passes
                    through our relay, encrypted. The relay doesn’t keep it.
                </p>
                <p>The site uses one cookie, which keeps you signed in.</p>

                <h2>Who else sees it</h2>
                <p>
                    We don’t sell or share any of this. The company that hosts
                    our server and the company that sends our email handle it
                    for us. We’ll name them here before accounts open to
                    everyone.
                </p>

                <h2>How long we keep it</h2>
                <p>
                    Delete your account on this site or in the app and
                    everything above is deleted at once. Copies of the database
                    made in case of a failure are deleted within 30 days, and
                    server logs, which hold internet addresses, within 14. Your
                    notebooks stay on your iPads.
                </p>

                {contact && (
                    <>
                        <h2>Questions</h2>
                        <p>
                            Write to <a href={`mailto:${contact}`}>{contact}</a>
                            .
                        </p>
                    </>
                )}
            </article>
        </SiteFrame>
    )
}

export const Route = createFileRoute('/privacy')({
    head: () => ({
        meta: [
            { title: 'Privacy · TuberNotes' },
            {
                name: 'description',
                content: 'A free notebook for iPad and Apple Pencil.',
            },
        ],
    }),
    component: Privacy,
})
