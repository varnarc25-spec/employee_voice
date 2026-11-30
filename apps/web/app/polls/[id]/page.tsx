const base = process.env.EMPLOYEE_VOICE_API ?? "http://127.0.0.1:5080";

interface PublicPoll {
  question: string;
  format: string;
  status: string;
  responses: number | null;
  disclaimer: string;
}

export default async function PublicPollPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  let poll: PublicPoll | null = null;
  try {
    const response = await fetch(`${base}/api/v1/public/polls/${id}`, { cache: "no-store" });
    if (response.ok) poll = await response.json() as PublicPoll;
  } catch {
    poll = null;
  }
  return (
    <main style={{ maxWidth: 720, margin: "0 auto", padding: "48px 20px" }}>
      <p><a href="/polls">Polls</a></p>
      {poll ? (
        <>
          <h1>{poll.question}</h1>
          <p>{poll.format} · {poll.status}</p>
          <p>{poll.responses === null ? "Results are hidden." : `${poll.responses} responses`}</p>
          <p>{poll.disclaimer}</p>
        </>
      ) : <p>This poll is not available.</p>}
    </main>
  );
}
