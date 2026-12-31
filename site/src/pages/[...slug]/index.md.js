import { markdown, pages, reply, slug } from "../../markdown.js";
export const getStaticPaths = async () => (await pages()).map(page => ({ params: { slug: slug(page) }, props: { page } }));
export const GET = async ({ props }) => reply(await markdown(props.page));
