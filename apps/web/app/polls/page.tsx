const base = process.env.EMPLOYEE_VOICE_API ?? "http://127.0.0.1:5080";

interface PublicPolls {
  disclaimer: string;
  items: { id: string; question: string; format: string; status: string; closesAt: string }[];
}

export default async function PollsPage() {
  let body: PublicPolls = { disclaimer: "These results reflect participation on Employee Voice India and do not necessarily represent the opinions of the general population.", items: [] };
  try {
    const response = await fetch(`${base}/api/v1/public/polls`, { cache: "no-store" });
    if (response.ok) body = await response.json() as PublicPolls;
  } catch {
    body = { ...body, disclaimer: "The poll list is unavailable right now." };
  }
  return (
    <main style={{ maxWidth: 720, margin: "0 auto", padding: "48px 20px" }}>
      <h1>Polls</h1>
      <p>{body.disclaimer}</p>
      <ul>
        {body.items.map((item) => (
          <li key={item.id}>
            <strong>{item.question}</strong>
            <div>{item.format} · {item.status}</div>
          </li>
        ))}
      </ul>
    </main>
  );
}
