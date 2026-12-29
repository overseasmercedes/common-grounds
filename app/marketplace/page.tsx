
export default function MarketplacePage() {
  const listings = [
    {
      title: "Small bookshelf",
      price: "$25",
      category: "For Sale",
      seller: "Sarah M.",
      description: "Good condition. Moving next month.",
    },
    {
      title: "Moving boxes",
      price: "Free",
      category: "Free Items",
      seller: "James L.",
      description: "Several boxes available for pickup.",
    },
    {
      title: "Looking for a drill",
      price: "Borrow",
      category: "Borrow & Lend",
      seller: "Alex R.",
      description: "Need a drill for a small weekend project.",
    },
  ];

  return (
    <main className="min-h-screen bg-[#F5F7F5] text-slate-800">
      <div className="mx-auto max-w-5xl px-6 py-8">

        <div className="flex flex-wrap items-center justify-between gap-4">
          <div>
            <h1 className="text-3xl font-bold">Marketplace</h1>
            <p className="mt-2 text-slate-500">
              Buy, sell, share, and borrow within your community.
            </p>
          </div>

          <button className="rounded-lg bg-teal-800 px-5 py-3 text-sm font-medium text-white hover:bg-teal-700">
            + Create Listing
          </button>
        </div>

        <div className="mt-8 flex flex-wrap gap-2">
          {["All", "For Sale", "Free Items", "Borrow & Lend", "Wanted"].map(
            (category) => (
              <button
                key={category}
                className={`rounded-full border px-4 py-2 text-sm ${
                  category === "All"
                    ? "border-teal-800 bg-teal-800 text-white"
                    : "border-slate-200 bg-white text-slate-600 hover:bg-teal-50"
                }`}
              >
                {category}
              </button>
            )
          )}
        </div>

        <section className="mt-8">
          <h2 className="mb-4 text-xl font-semibold">
            Recent listings
          </h2>

          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            {listings.map((listing) => (
              <article
                key={listing.title}
                className="overflow-hidden rounded-xl border border-slate-200 bg-white shadow-sm"
              >
                <div className="flex h-40 items-center justify-center bg-slate-100 text-sm text-slate-400">
                  Listing photo
                </div>

                <div className="p-5">
                  <p className="text-xs text-slate-500">
                    {listing.category}
                  </p>

                  <h3 className="mt-1 text-lg font-semibold">
                    {listing.title}
                  </h3>

                  <p className="mt-1 text-xl font-bold text-teal-800">
                    {listing.price}
                  </p>

                  <p className="mt-3 text-sm text-slate-500">
                    {listing.description}
                  </p>

                  <p className="mt-4 text-xs text-slate-500">
                    Posted by {listing.seller}
                  </p>

                  <button className="mt-4 w-full rounded-lg border border-teal-800 py-2 text-sm font-medium text-teal-800 hover:bg-teal-50">
                    Contact Neighbor
                  </button>
                </div>
              </article>
            ))}
          </div>
        </section>

      </div>
    </main>
  );
}
