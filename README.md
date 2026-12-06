# Blue Collar

**The electrician, plumber, and cleaner simulator for inZOI.**

Blue Collar turns your Zoi into a licensed tradesperson. Accept call-out jobs using the Freelancer app, travel to clients' homes across the city, and fix what's broken or clean dirty houses. Do good work and your rating climbs. Cut corners and the client will let you know.

## Features

- **A new Blue Collar tab in the Freelancer app** with 13 jobs across three trades: plumber, electrician, and cleaner.
- **Plumbing and Electrical licenses** you can apply for using any computer or laptop.
- **Real house calls.** Every job sends you to a home somewhere in the city. The house is marked on the world map with a pulsing job icon.
- **Things are actually broken.** When you arrive, the fixture you were called about will be in need of repair. You have to find it in the house and repair it with the game's own repair actions.
- **Your Housework skill matters.** Faster repairs, cleaner results, and fewer disasters as you improve.
- **Job listings that come and go.** Each day, jobs open and close at different hours. Some days are busy, some are quiet, so it's worth checking the app.
- **Rewarded like any freelancer.** Quick work earns bonus pay, extra trust and a better chance of a tip, and your first completed job earns the "first freelance job" milestone.
- **Clients review your cleaning.** Fall short of their standards and you'll be charged a penalty fee. Increase your Housework skill to ensure your work is acceptable.
- **Not every call-out goes to plan.** Wrong addresses, prank listings, clients who change their mind, and repairs that go badly wrong all happen.

## Getting started

- **Raise your Zoi's Housework skill to level 3.** Both licenses require it.
- **Use a computer or laptop and choose "Apply for Plumbing License" or "Apply for Electrical License".** Your application is reviewed, and the result arrives about 2 hours later.
- **Open the Freelancer app on your smartphone and go to the Blue Collar tab.** Accept a job you're qualified for.
- **Travel to the client's house.** It's marked on the world map. You'll be let in when you arrive, even if no one is home.
- **Do the work,** then head home or straight to the next call.

Cleaning jobs don't need a license, so you can start earning right away.

## How jobs works

Pay depends on difficulty. Plumbing and electrical jobs need the matching license, and harder ones unlock as your license grade rises with completed jobs and trust. Cleaning jobs need no license, so any of them can be taken at any time. Just make sure your Housework is up to the client's standards (see below). Every job has a time limit, and finishing well inside it earns a bonus.

**Repairs.** The fixture you were called about breaks when you arrive. Find it and use its Repair action. Expert jobs require two repairs, and you can do them in either order. A "sink" can be a kitchen sink or a bathroom washstand.

**Cleaning.** Once you're inside the client's home the "Clean the Floors" action becomes available on your Zoi. Bigger cleans also need chores done around the house: clean dirty objects, do the laundry, freshen up beds, and take out the trash. You'll need a vacuum, broom, or mop on the lot. Two hours after you finish, the client reviews your work against the Housework level they expect, from 3 for a quick clean up to 6 for a full house clean.

## When things go wrong

- **Wrong address.** The listed lot is empty. The job is called off and your rating isn't affected. Houses you build on an empty lot can be used for Blue Collar jobs.
- **Prank listing.** The job is at your own home. It's called off with no effect on your rating.
- **The client changed their mind.** The house doesn't have the fixture, or the cleaning tools, the job needs. The job is called off with no effect on your rating.
- **A ruined appliance.** Electrical repairs on TVs, PCs and fridges can fail below Housework level 8, leaving the appliance as garbage. The job fails on the spot, the unhappy client charges you 100 Meow, and you lose trust.
- **Electric shock.** A failed electrical repair carries a small risk of a fatal shock. **Licensed electricians are protected**, so get your Electrical License before you start poking at TVs.
- **Running out of time.** The job fails and you lose trust.
- **A bad cleaning review.** If your Housework is below what the client expected, you're charged a 100 Meow penalty.

## Known issues/limitations

Unfortunately it doesn't appear to be possible to ensure the client lives at the location specified on a job listing. The client can be any Zoi in the city and the job site can be any house or empty lot on the map, the prank listings and wrong addresses are used to get around that. However, it does add a bit of extra realism to the gameplay.

## Tips

- Be quick. Finishing within 60–90% of the time limit pays 7–10% extra, earns extra trust and makes a tip more likely.
- Raise Housework before taking on Hard and Expert jobs: you'll repair faster, ruin fewer appliances, and pass more cleaning reviews.
- Can't find the broken fixture? Listen and look for the sparks or leaking water. Big houses can have several sinks or TVs.
- The listings change over the day. If there's nothing for you right now, check back in an hour or two.

## Compatibility

Blue Collar adds new data rows and a small Lua script; no vanilla jobs are removed. It does make small changes to some shared game data:

- The repair interactions for sinks, washstands, baths, toilets, TVs, PCs, ranges and fridges get extra tags, so the job can count them.
- The vanilla electric-shock script gets a check for the Electrical License.

Mods that rewrite those same rows may conflict. Text is in English.
