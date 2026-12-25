import { Link, createFileRoute } from '@tanstack/react-router'

import { HeroIpad } from '@/components/HeroIpad.tsx'
import { Choice, Feature, Get, SiteFrame } from '@/components/Site.tsx'

const Home = () => (
    <SiteFrame show>
        <section className='hero'>
            <div className='band'>
                <div className='stand'>
                    <HeroIpad />
                </div>
                <h1>
                    The notebook you kept asking for. <em>It’s free.</em>
                </h1>
                <p className='lead'>
                    Bring your whole Goodnotes library with you, folders and
                    all. Then try the things you’ve been waiting for.
                </p>
                <div className='actions'>
                    <a className='button' href='#get'>
                        Get it free
                    </a>
                    <Link to='/move-from-goodnotes'>See how to move</Link>
                </div>
            </div>
        </section>

        <section id='switch' className='band'>
            <h2>Your Goodnotes library comes with you</h2>
            <p className='lead'>
                Back up Goodnotes to one file and open it in TuberNotes. Every
                notebook lands in the folder it was in, and handwriting comes in
                as ink you can still edit.
            </p>
            <p>
                <Link className='more' to='/move-from-goodnotes'>
                    How to do it, with pictures
                </Link>
            </p>
            <img
                className='screen'
                src='/static/shots/library.webp'
                width='2000'
                height='1379'
                alt='TuberNotes Home, with colored folders and the covers of handwritten notebooks'
                loading='lazy'
            />
            <div className='leave'>
                <div>
                    <h3>Leave whenever you want</h3>
                    <p>Take one page or the whole library.</p>
                </div>
                <dl>
                    <div>
                        <dt>PDF</dt>
                        <dd>
                            Sharp at any size, and kept up to date in your own
                            cloud if you like
                        </dd>
                    </div>
                    <div>
                        <dt>PNG</dt>
                        <dd>One picture a page</dd>
                    </div>
                    <div>
                        <dt>Goodnotes</dt>
                        <dd>Every notebook in one file, folders and all</dd>
                    </div>
                    <div>
                        <dt>.spud</dt>
                        <dd>Our own, with everything still editable</dd>
                    </div>
                </dl>
            </div>
        </section>

        <section id='features' className='dark'>
            <div className='band'>
                <h2>What you get when you switch</h2>
                <p className='lead'>All of it is free.</p>
                <ul className='features'>
                    <Feature
                        size='big'
                        picture='layers'
                        alt='A drawing of a cell with its labels on their own layer'
                        title='Layers'
                        text='Hide the labels and quiz yourself. Lock the drawing so nothing smudges it.'
                    />
                    <Feature
                        size='small'
                        picture='table'
                        alt='A table of series tests, filled in by hand'
                        title='Tables you write in'
                        text='Rows grow as you write. Move a column and your handwriting goes along.'
                    />
                    <Feature
                        size='small'
                        picture='tasks'
                        alt='A list of handwritten to-dos from two notebooks'
                        title='To-dos in your handwriting'
                        text='Circle a line and make it a task. Tick it here or on its page.'
                    />
                    <Feature
                        size='big'
                        picture='tabs'
                        alt='A lecture page with colored tabs down its side'
                        title='Side tabs and tags'
                        text='Tabs like a binder’s, and tags that find every page they’re on.'
                    />
                    <Feature
                        size='big'
                        picture='tape'
                        alt='Study questions with strips of tape over the answers'
                        title='Tape'
                        text='Cover the answers, then tap a strip to check yourself.'
                    />
                    <Feature
                        size='small'
                        picture='ruler'
                        alt='A see-through ruler lying at an angle on a page'
                        title='A ruler that knows its angle'
                        text='Slide it with one finger, turn it with two.'
                    />
                </ul>
            </div>
        </section>

        <section id='pencil' className='band'>
            <h2>Your Pencil can do more than erase</h2>
            <p className='lead'>
                Every gesture is yours to change, and there’s one for whichever
                Apple Pencil you have.
            </p>
            <div className='gestures choose'>
                <fieldset>
                    <legend>Gestures</legend>
                    <Choice
                        set='gesture'
                        title='Squeeze'
                        text='The wheel opens at the tip. Lean toward a tool and let go.'
                        picked
                    />
                    <Choice
                        set='gesture'
                        title='Squeeze and write'
                        text='Highlight, select or erase for as long as you squeeze. Let go and you’re back on your pen.'
                    />
                    <Choice
                        set='gesture'
                        title='Double tap'
                        text='Goes between the two tools you choose.'
                    />
                    <Choice
                        set='gesture'
                        title='Draw and hold'
                        text='Pause at the end of a rough shape and it comes out clean.'
                    />
                    <Choice
                        set='gesture'
                        title='Scribble'
                        text='Scratch a word out and it’s gone.'
                    />
                    <Choice
                        set='gesture'
                        title='Circle'
                        text='Loop something, hold, and it’s selected.'
                    />
                </fieldset>
                <div className='stack'>
                    <img
                        src='/static/shots/pencil-squeeze.webp'
                        alt='Settings for squeeze, with the wheel open at the Pencil’s tip'
                        loading='lazy'
                    />
                    <img
                        src='/static/shots/pencil-squeeze-write.webp'
                        alt='Settings for squeeze and write'
                        loading='lazy'
                    />
                    <img
                        src='/static/shots/pencil-double-tap.webp'
                        alt='Settings for double tap'
                        loading='lazy'
                    />
                    <img
                        src='/static/shots/pencil-hold.webp'
                        alt='Settings for draw and hold'
                        loading='lazy'
                    />
                    <img
                        src='/static/shots/pencil-scribble.webp'
                        alt='Settings for scribble'
                        loading='lazy'
                    />
                    <img
                        src='/static/shots/pencil-circle.webp'
                        alt='Settings for circle'
                        loading='lazy'
                    />
                </div>
            </div>
            <p className='note'>
                Squeeze needs Apple Pencil Pro. On any other, hold the tip still
                and the wheel opens there.
            </p>
        </section>

        <section id='ask' className='dark'>
            <div className='band choose'>
                <h2>It reads your handwriting. Ask it anything.</h2>
                <p className='lead'>
                    Ask about the page, or circle the part you’re stuck on.
                </p>
                <fieldset>
                    <legend>Things to ask</legend>
                    <Choice set='question' title='Check my work' picked />
                    <Choice set='question' title='Quiz me on this' />
                    <Choice set='question' title='Make flashcards' />
                    <Choice set='question' title='Show me the graph' />
                    <Choice set='question' title='Where was this?' />
                </fieldset>
                <div className='stack'>
                    <p>
                        It writes its notes beside your lines, on a layer of
                        their own.
                    </p>
                    <p>Questions from your pages, marked as you go.</p>
                    <p>Keep the ones you want, then go over them in Review.</p>
                    <p>Drag the slider and watch the curve change.</p>
                    <p>
                        It looks through your notebooks and PDFs, and links the
                        page.
                    </p>
                </div>
                <div className='stack'>
                    <img
                        src='/static/shots/ask-check.webp'
                        alt='The Ask pane checking a page of calculus, with its notes written on the page'
                        loading='lazy'
                    />
                    <img
                        src='/static/shots/ask-quiz.webp'
                        alt='A quiz made from the page'
                        loading='lazy'
                    />
                    <img
                        src='/static/shots/ask-cards.webp'
                        alt='Flashcards made from the page'
                        loading='lazy'
                    />
                    <img
                        src='/static/shots/ask-graph.webp'
                        alt='A graph with a slider'
                        loading='lazy'
                    />
                    <img
                        src='/static/shots/ask-cited.webp'
                        alt='An answer with links to a textbook and lecture notes'
                        loading='lazy'
                    />
                </div>
                <p className='note'>
                    Screenshots from TuberNotes, with a sample page and sample
                    answers.
                </p>
                <ul className='facts'>
                    <li>
                        <h3>Your ink stays yours</h3>
                        <p>
                            Keep its notes or clear them. They stay out of what
                            you export.
                        </p>
                    </li>
                    <li>
                        <h3>It looks where you say</h3>
                        <p>
                            This page, this notebook, or your whole library.
                            Locked notebooks are always left out.
                        </p>
                    </li>
                    <li>
                        <h3>No extra subscription</h3>
                        <p>
                            Sign in with the ChatGPT plan you have, or use your
                            own Claude or OpenAI key.
                        </p>
                    </li>
                </ul>
            </div>
        </section>

        <section className='band'>
            <h2>Made for studying</h2>
            <ul className='features'>
                <Feature
                    size='big'
                    picture='recording'
                    alt='A recording with its transcript beside the notes'
                    title='Recordings you can read'
                    text='Typed out on your iPad as it’s said. Tap a line to hear it again.'
                />
                <Feature
                    size='small'
                    picture='review'
                    alt='A flashcard made from handwriting'
                    title='Flashcards from your notes'
                    text='Each card comes back when you’re about to forget it.'
                />
                <Feature
                    size='small'
                    picture='zoom'
                    alt='Writing large in a strip at the foot of the page'
                    title='Zoom window'
                    text='Write big at the bottom, and it lands small and neat on the page.'
                />
                <Feature
                    size='big'
                    picture='search'
                    alt='Home searching handwriting, typed text and a PDF for one word'
                    title='Search that reads handwriting'
                    text='Yours, plus every PDF, photo and whiteboard.'
                />
                <Feature
                    size='big'
                    picture='planner'
                    alt='A week planner page with calendar events printed on it'
                    title='Planners that know your calendar'
                    text='Your events are on the page, with room to write around them.'
                />
                <Feature
                    size='small'
                    picture='text'
                    alt='Handwritten notes selected, and the same words as text below'
                    title='Handwriting to text'
                    text='Or straighten it instead, and keep your own letters.'
                />
            </ul>
            <p className='rest'>
                <strong>And there’s more:</strong> two-finger undo, notebooks
                locked with Face ID, Word and PowerPoint import, a toolbar you
                arrange, whiteboards, dark pages, two notebooks side by side,
                widgets, Siri, and backup to iCloud, Google Drive, Dropbox or
                OneDrive.
            </p>
        </section>

        <section id='get' className='band'>
            <img
                src='/static/potato.webp'
                width='230'
                height='230'
                alt='The TuberNotes potato'
                loading='lazy'
            />
            <h2>
                Bring your notebooks over. <em>It’s free.</em>
            </h2>
            <p>For iPad with iPadOS 26 or later</p>
            <div className='actions'>
                <Get />
                <Link to='/move-from-goodnotes'>See how to move</Link>
            </div>
        </section>
    </SiteFrame>
)

export const Route = createFileRoute('/')({
    head: () => ({
        meta: [
            { title: 'TuberNotes, a free notebook for iPad and Apple Pencil' },
            {
                name: 'description',
                content:
                    'A free notebook for iPad and Apple Pencil. Bring your whole Goodnotes library with you, folders and all.',
            },
        ],
    }),
    component: Home,
})
