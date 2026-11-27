## Deploy

Requirements: Terraform `>= 1.7.0`, AWS CLI credentials with permissions to create the resources, and an AWS account.

```bash
terraform init
terraform fmt -check
terraform validate
terraform plan
terraform apply
```

Set `alert_email` in `terraform.tfvars` to an address you control and confirm the SNS subscription email. After deployment, retrieve the application URL:

```bash
terraform output application_url
```

Clean up when finished (only if the environment is no longer needed):

```bash
terraform destroy
```



<img width="3222" height="2142" alt="inovaqo_aws_architecture" src="https://github.com/user-attachments/assets/b489a08f-bd81-436c-9f3c-2484e4abb53c" />
