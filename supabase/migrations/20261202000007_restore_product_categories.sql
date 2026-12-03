alter table public.products
    add column category text check (category in ('merchandise', 'supplement')),
    add column supplement_form text check (supplement_form in ('powder', 'drinkable', 'capsule', 'tablet', 'other')),
    add constraint products_supplement_form_category_check check (supplement_form is null or category is not distinct from 'supplement');

-- Restore classification for the products previously imported with these V1 IDs.
update public.products as product
set category = source.category, supplement_form = source.supplement_form
from (values
    ('1747fe85-df30-44d5-bf10-d2bedd757a8c'::uuid, 'supplement', 'powder'),
    ('71620892-db07-409a-8bb2-e19874bef4f8'::uuid, 'supplement', 'powder'),
    ('cb0b6f73-4687-4fb6-ac37-21a26b9ca8d9'::uuid, 'merchandise', null),
    ('16ec2be3-bc7a-4224-ac5c-ca63b45842d9'::uuid, 'supplement', 'tablet'),
    ('3c54f42d-12fe-449d-aa16-c64a1707c3e2'::uuid, 'supplement', 'capsule'),
    ('5b5a5ef7-5325-4533-9216-b1066cac4022'::uuid, 'supplement', 'powder'),
    ('70ed0aae-b63d-41ec-b4d3-cc70c6fafa2c'::uuid, 'merchandise', null),
    ('4961ccdc-30cf-497a-9476-9742e0f124b4'::uuid, 'supplement', 'powder'),
    ('19cfa475-5966-4b91-aeba-5369ea3d84a3'::uuid, 'supplement', 'powder'),
    ('e2af3a80-4374-4764-82f1-71aa7841adcf'::uuid, 'merchandise', null),
    ('6e8e918a-74da-4a03-b589-9bf84c772c7c'::uuid, 'supplement', 'powder'),
    ('03101711-ef62-41eb-848d-c2bc71bd8201'::uuid, 'merchandise', null),
    ('5a904197-44d3-48f2-a5bf-e10999901874'::uuid, 'supplement', 'powder'),
    ('3fa1f9c9-d6fa-4a46-aeb9-c2e695dba4ad'::uuid, 'merchandise', null),
    ('2b62b944-6024-47cb-b03d-d53725625b41'::uuid, 'supplement', 'powder'),
    ('ce5ce123-6037-41f8-b066-35cf333232d3'::uuid, 'supplement', 'powder'),
    ('4263b7c7-64a5-4eb2-9aeb-4330c2348140'::uuid, 'merchandise', null),
    ('67c99868-3b92-42ba-ae1a-7bec45bcfadb'::uuid, 'supplement', 'tablet'),
    ('8d0952e8-baab-4b9e-91de-90ce98a87d2f'::uuid, 'supplement', 'powder'),
    ('c6fc11bf-df7f-41c5-b00a-9e53da808d33'::uuid, 'merchandise', null)
) as source(product_id, category, supplement_form)
where product.product_id = source.product_id;
