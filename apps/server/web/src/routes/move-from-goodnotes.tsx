import { Link, createFileRoute } from '@tanstack/react-router'

import { Get, SiteFrame } from '@/components/Site.tsx'

const MoveFromGoodnotes = () => (
    <SiteFrame show>
        <section className='band top'>
            <h1>Move from Goodnotes, step by step</h1>
            <p className='lead'>
                Save everything in Goodnotes as one file, then open that file in
                TuberNotes. Your notebooks stay in Goodnotes too, and TuberNotes
                is free, so there’s nothing to lose by trying.
            </p>
            <nav className='jumps' aria-label='On this page'>
                <a href='#save'>In Goodnotes</a>
                <a href='#open'>In TuberNotes</a>
                <a href='#one'>Just one notebook</a>
                <a href='#help'>If something goes wrong</a>
            </nav>
        </section>

        <section id='save' className='band'>
            <h2>First, in Goodnotes</h2>
            <ol className='steps'>
                <li>
                    <div>
                        <span>Step 1</span>
                        <h3>Tap your initials</h3>
                        <p>
                            On Documents, they’re in the circle at the top
                            right.
                        </p>
                    </div>
                    <img
                        src='/static/goodnotes/library.svg'
                        width='628'
                        height='354'
                        alt='The Goodnotes library with the round button at the top right marked'
                    />
                </li>
                <li>
                    <div>
                        <span>Step 2</span>
                        <h3>Tap Cloud &amp; Backup</h3>
                        <p>It’s in the menu that opens.</p>
                    </div>
                    <img
                        src='/static/goodnotes/menu.svg'
                        width='430'
                        height='242'
                        alt='The Goodnotes menu with Cloud &amp; Backup marked'
                        loading='lazy'
                    />
                </li>
                <li>
                    <div>
                        <span>Step 3</span>
                        <h3>Tap Manual Backup Documents</h3>
                        <p>
                            Some versions call it <b>Manual Backup</b>. It isn’t
                            the same as Automatic Backup, which can save PDFs
                            you can’t edit.
                        </p>
                    </div>
                    <img
                        src='/static/goodnotes/backup.svg'
                        width='420'
                        height='236'
                        alt='The Cloud &amp; Backup window with Manual Backup Documents marked'
                        loading='lazy'
                    />
                </li>
                <li>
                    <div>
                        <span>Step 4</span>
                        <h3>Tap Back Up Now, then wait</h3>
                        <p>
                            Keep Goodnotes open and the screen on until it’s
                            done. If you switch apps, the backup stops and you
                            start again. Then choose <b>Save to Files</b>.
                        </p>
                    </div>
                    <div className='file'>
                        <img
                            src='/static/goodnotes/zip.svg'
                            width='84'
                            height='104'
                            alt=''
                            loading='lazy'
                        />
                        <p>
                            <b>Your backup, ending in .zip</b> Every notebook,
                            in one file. Leave it zipped.
                        </p>
                    </div>
                </li>
            </ol>
            <p className='note'>
                The Goodnotes pictures are drawings of its menus. Yours may look
                a little different.
            </p>
        </section>

        <section id='open' className='band'>
            <h2>Then, in TuberNotes</h2>
            <ol className='steps wide'>
                <li>
                    <div>
                        <span>Step 5</span>
                        <h3>Open Settings, then Backup &amp; sync</h3>
                        <p>
                            Tap <b>Import a GoodNotes backup</b> and choose the
                            file you saved.
                        </p>
                    </div>
                    <div className='marked settings'>
                        <img
                            src='/static/shots/settings.webp'
                            width='1800'
                            height='1182'
                            alt='TuberNotes Settings open on Backup &amp; sync, with Import a GoodNotes backup marked'
                            loading='lazy'
                        />
                    </div>
                </li>
                <li>
                    <div>
                        <span>Step 6</span>
                        <h3>Let it run</h3>
                        <p>
                            A big library takes a while. A bar shows how far
                            it’s got, and a note like this one tells you when
                            it’s done.
                        </p>
                    </div>
                    <img
                        src='/static/shots/imported.webp'
                        width='1600'
                        height='1103'
                        alt='TuberNotes Home with a note that says 37 notebooks imported into My Goodnotes'
                        loading='lazy'
                    />
                </li>
                <li>
                    <div>
                        <span>Step 7</span>
                        <h3>Find them in a new folder</h3>
                        <p>
                            It’s named after the file. Inside, your notebooks
                            are in the folders they were in.
                        </p>
                    </div>
                    <img
                        src='/static/shots/folder.webp'
                        width='1600'
                        height='1103'
                        alt='The new folder in TuberNotes with the notebooks that came over'
                        loading='lazy'
                    />
                </li>
            </ol>
        </section>

        <section id='one'>
            <div className='band'>
                <div>
                    <h2>Just one notebook</h2>
                    <ol>
                        <li>
                            In Goodnotes, tap the arrow by the notebook’s name,
                            then <b>Export</b>.
                        </li>
                        <li>
                            Choose <b>Goodnotes</b> as the format. A PDF comes
                            over as a picture you can write on, not as ink you
                            can edit.
                        </li>
                        <li>Save it to Files.</li>
                        <li>
                            In TuberNotes, tap <b>New</b>, then <b>Import</b>,
                            and choose it.
                        </li>
                    </ol>
                </div>
                <div className='marked new'>
                    <img
                        src='/static/shots/new.webp'
                        width='1300'
                        height='868'
                        alt='The New menu in TuberNotes, with Import marked'
                        loading='lazy'
                    />
                </div>
            </div>
        </section>

        <section id='help' className='band'>
            <h2>If something goes wrong</h2>
            <dl>
                <div>
                    <dt>The import stopped partway</dt>
                    <dd>
                        Import the same file again. It carries on from where it
                        stopped, and nothing comes in twice.
                    </dd>
                </div>
                <div>
                    <dt>Goodnotes stopped backing up</dt>
                    <dd>
                        It was probably put in the background. Open it, start
                        the backup again, and leave it on screen. Plugging in
                        the iPad helps with a big library.
                    </dd>
                </div>
                <div>
                    <dt>There isn’t enough space</dt>
                    <dd>
                        TuberNotes says how much it needs before it starts. Once
                        your notebooks are in, you can delete the .zip from
                        Files.
                    </dd>
                </div>
                <div>
                    <dt>A page looks a little different</dt>
                    <dd>
                        TuberNotes tells you when that might happen. The page in
                        Goodnotes hasn’t changed, so you can check one against
                        the other.
                    </dd>
                </div>
                <div>
                    <dt>You want to go back</dt>
                    <dd>
                        In Settings, open Backup &amp; sync and tap Export to
                        GoodNotes. You get all your notebooks in one file.
                    </dd>
                </div>
            </dl>
            <div className='actions'>
                <Get />
                <Link to='/' hash='features'>
                    See what’s new to you
                </Link>
            </div>
        </section>
    </SiteFrame>
)

export const Route = createFileRoute('/move-from-goodnotes')({
    head: () => ({
        meta: [
            { title: 'Move from Goodnotes · TuberNotes' },
            {
                name: 'description',
                content:
                    'How to bring your Goodnotes notebooks to TuberNotes, with a picture of each step.',
            },
        ],
    }),
    component: MoveFromGoodnotes,
})
